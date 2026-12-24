import Foundation

public struct EventConsolidator: Sendable {
    public init() {}

    /// Consolidates only genuine repetitions, reminders, and date updates about
    /// the EXACT same event into a single checklist item, preserving date-change
    /// history and keeping the latest message on top.
    public func consolidate(_ items: [FeedItem]) -> [FeedItem] {
        var result: [FeedItem] = []
        let ordered = items.sorted { $0.timestamp < $1.timestamp }
        for item in ordered {
            if let matchIdx = result.firstIndex(where: { isSameEvent($0, item) }) {
                result[matchIdx] = merge(existing: result[matchIdx], incoming: item).item
            } else {
                result.append(item)
            }
        }
        return Self.sortFeedItems(result)
    }

    public func merge(existing: FeedItem, incoming: FeedItem) -> (item: FeedItem, resurfacedAsUnread: Bool) {
        let existingMsg = normalizedRawMessage(existing.fullMessage ?? existing.details)
        let incomingMsg = normalizedRawMessage(incoming.fullMessage ?? incoming.details)

        let existingHistoryMsgs = (existing.relatedMessages ?? []).map { normalizedRawMessage($0.text) }
        let isExactDuplicate = (!incomingMsg.isEmpty && (incomingMsg == existingMsg || existingHistoryMsgs.contains(incomingMsg)))
            || (abs(incoming.timestamp.timeIntervalSince(existing.timestamp)) < 1 && existing.sender == incoming.sender && incoming.title == existing.title)

        if isExactDuplicate {
            var kept = existing
            if kept.urlOrAttachment == nil { kept.urlOrAttachment = incoming.urlOrAttachment }
            if kept.dueText == nil && incoming.dueText != nil {
                kept.dueText = incoming.dueText
                kept.dueDate = incoming.dueDate
                kept.dueBasis = incoming.dueBasis
            }
            return (kept, false)
        }

        let incomingIsNewer = incoming.timestamp >= existing.timestamp
        let newer = incomingIsNewer ? incoming : existing
        let older = incomingIsNewer ? existing : incoming

        var merged = existing
        var history = existing.dateHistory ?? []
        for entry in (incoming.dateHistory ?? []) where !history.contains(where: { $0.previousDueText == entry.previousDueText && $0.newDueText == entry.newDueText }) {
            history.append(entry)
        }

        let olderDue = normalizedDue(older.dueText)
        let newerDue = normalizedDue(newer.dueText)
        var didChangeDate = false
        if let oDue = olderDue, let nDue = newerDue, oDue.caseInsensitiveCompare(nDue) != .orderedSame {
            let reason = inferDateChangeReason(
                text: (newer.fullMessage ?? newer.details),
                oldDate: older.dueDate,
                newDate: newer.dueDate
            )
            if !history.contains(where: {
                $0.previousDueText.caseInsensitiveCompare(oDue) == .orderedSame &&
                $0.newDueText.caseInsensitiveCompare(nDue) == .orderedSame
            }) {
                history.append(DateChangeEntry(
                    previousDueText: oDue,
                    newDueText: nDue,
                    changedAt: newer.timestamp,
                    reason: reason
                ))
            }
            merged.dueText = nDue
            merged.dueDate = newer.dueDate
            merged.dueBasis = newer.dueBasis
            didChangeDate = true
        } else if let nDue = newerDue {
            merged.dueText = nDue
            merged.dueDate = newer.dueDate
            merged.dueBasis = newer.dueBasis
        } else if let oDue = olderDue {
            merged.dueText = oDue
            merged.dueDate = older.dueDate
            merged.dueBasis = older.dueBasis
        }

        merged.dateHistory = history.isEmpty ? nil : history.sorted { $0.changedAt > $1.changedAt }

        var related = existing.relatedMessages ?? []
        let olderText = (older.fullMessage ?? older.details).trimmingCharacters(in: .whitespacesAndNewlines)
        if !olderText.isEmpty && !related.contains(where: { normalizedRawMessage($0.text) == normalizedRawMessage(olderText) }) {
            related.append(RelatedMessageEntry(
                sender: older.sender,
                text: olderText,
                timestamp: older.timestamp,
                isReminder: true
            ))
        }
        for entry in (incoming.relatedMessages ?? []) where !related.contains(where: { normalizedRawMessage($0.text) == normalizedRawMessage(entry.text) }) {
            related.append(entry)
        }
        merged.relatedMessages = related.sorted { $0.timestamp > $1.timestamp }
        merged.reminderCount = merged.relatedMessages?.count ?? 0

        merged.fullMessage = newer.fullMessage ?? older.fullMessage
        merged.details = newer.details.isEmpty ? older.details : newer.details
        merged.sender = newer.sender
        merged.timestamp = newer.timestamp
        merged.groupName = newer.groupName

        if existing.kind == .deadline || incoming.kind == .deadline || merged.dueDate != nil {
            merged.kind = .deadline
        } else if existing.kind == .todo || incoming.kind == .todo {
            merged.kind = .todo
        }

        if merged.subject == "General" && incoming.subject != "General" {
            merged.subject = incoming.subject
        }

        merged.priority = max(existing.priority, incoming.priority)
        if existing.tone == .strict || incoming.tone == .strict || merged.priority == .critical || merged.priority == .high {
            merged.tone = .strict
        } else {
            merged.tone = .normal
        }

        if merged.urlOrAttachment == nil {
            merged.urlOrAttachment = incoming.urlOrAttachment
        }

        let resurfaced = incomingIsNewer && (didChangeDate || !existing.isRead || incoming.timestamp.timeIntervalSince(existing.timestamp) > 60)
        if resurfaced && incomingIsNewer {
            merged.isRead = false
            merged.readAt = nil
        }

        return (merged, resurfaced && existing.isRead)
    }

    public func isSameEvent(_ a: FeedItem, _ b: FeedItem) -> Bool {
        if a.id == b.id { return true }
        guard a.groupKind == b.groupKind else { return false }

        // Study materials / non-notice PDF attachments merge ONLY when pointing to the exact same file or URL.
        if a.kind == .material || b.kind == .material {
            guard a.kind == .material && b.kind == .material,
                  let ua = a.urlOrAttachment?.lowercased(),
                  let ub = b.urlOrAttachment?.lowercased(),
                  !ua.isEmpty, !ub.isEmpty else {
                return false
            }
            return ua == ub
        }

        let rawA = normalizedRawMessage(a.fullMessage ?? a.details)
        let rawB = normalizedRawMessage(b.fullMessage ?? b.details)
        if !rawA.isEmpty && rawA == rawB {
            return true
        }

        // Compare ONLY each item's own headline and concise summary (never massive PDF dumps or prior merged threads!)
        let focusA = "\(a.title) \(a.details)"
        let focusB = "\(b.title) \(b.details)"

        // 1) Never merge distinct numbered events (e.g., Assignment 1 vs Assignment 2, Test 1 vs Test 2)
        let numsA = numberedEventKeys(focusA)
        let numsB = numberedEventKeys(focusB)
        for (noun, valA) in numsA {
            if let valB = numsB[noun], valA != valB {
                return false
            }
        }

        // 2) Never merge distinct course-code scopes (e.g., TCS101 vs PCS154, or TCS101 alone vs TCS101+PCS151 marks)
        let codesA = extractCourseCodes(focusA)
        let codesB = extractCourseCodes(focusB)
        if !codesA.isEmpty && !codesB.isEmpty && codesA != codesB {
            return false
        }

        // 3) Never merge across distinct topic families (GP Marks vs Attendance Discrepancy vs Exam Venue vs Marks List vs Assignment vs Survey vs Viva)
        let topicsA = detectTopicFamilies(focusA)
        let topicsB = detectTopicFamilies(focusB)
        if !topicsA.isEmpty && !topicsB.isEmpty && topicsA.isDisjoint(with: topicsB) {
            return false
        }

        // 4) Strict high-precision title token overlap
        let titleTokA = specificTokens(a.title)
        let titleTokB = specificTokens(b.title)
        if titleTokA.count >= 2 && titleTokB.count >= 2 {
            let inter = titleTokA.intersection(titleTokB).count
            let union = titleTokA.union(titleTokB).count
            let jaccard = Double(inter) / Double(union)
            if jaccard >= 0.72 {
                return true
            }
        }

        // 5) Explicit reminder/postponement matching the EXACT same specific course + numbered/typed event
        //    (e.g., "TCS 101 Assignment 2 deadline is 1 Jan 2027" + "Reminder: TCS 101 Assignment 2 postponed to 5 Jan 2027")
        let sharedCodes = codesA.intersection(codesB)
        let sharedTopics = topicsA.intersection(topicsB)
        let hasMatchingNumber = numsA.contains { key, val in numsB[key] == val }
        let isFollowUp = hasFollowUpCue(rawA) || hasFollowUpCue(rawB)

        if !sharedCodes.isEmpty && codesA == codesB && !sharedTopics.isEmpty && isFollowUp {
            if hasMatchingNumber {
                return true
            }
            let focusTokA = specificTokens(focusA)
            let focusTokB = specificTokens(focusB)
            let union = focusTokA.union(focusTokB).count
            if union > 0 && Double(focusTokA.intersection(focusTokB).count) / Double(union) >= 0.55 {
                return true
            }
        }

        return false
    }

    public static func sortFeedItems(_ items: [FeedItem]) -> [FeedItem] {
        items.sorted { lhs, rhs in
            if lhs.isImportantSection != rhs.isImportantSection {
                return lhs.isImportantSection
            }
            if lhs.priority != rhs.priority {
                return lhs.priority > rhs.priority
            }
            switch (lhs.dueDate, rhs.dueDate) {
            case let (ld?, rd?) where ld != rd:
                return ld < rd
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                return lhs.timestamp > rhs.timestamp
            }
        }
    }

    /// Classifies an item into distinct academic topic families so unrelated notices
    /// sent by the same faculty member NEVER collapse into one checkbox.
    private func detectTopicFamilies(_ text: String) -> Set<String> {
        let lower = text.lowercased()
        var families: Set<String> = []

        if lower.contains("gp mark") || (lower.contains("certificate") && lower.contains("gp")) {
            families.insert("gp_marks")
        }
        if lower.contains("discrepanc") || (lower.contains("marked absent") && lower.contains("form")) {
            families.insert("attendance_discrepancy")
        }
        if lower.contains("examination venue") || lower.contains("reporting time") || lower.contains("seating") || lower.contains("morning shift") || lower.contains("afternoon shift") {
            families.insert("exam_venue")
        }
        if lower.contains("sessional") || lower.contains("test marks") || lower.contains("updated list") || lower.contains("marks sheet") || lower.contains("check their marks") || lower.contains("check your marks") || lower.contains("online_test_marks") {
            families.insert("marks_list")
        }
        if lower.contains("survey") || lower.contains("transportation") || lower.contains("feedback form") {
            families.insert("survey")
        }
        if lower.contains("assignment") {
            families.insert("assignment")
        }
        if lower.contains("binded sheet") || lower.contains("practical file") {
            families.insert("practical_file")
        }
        if lower.contains("quiz") || lower.contains("ilearn") || lower.contains("sessions quiz") {
            families.insert("quiz")
        }
        if lower.contains("viva") {
            families.insert("viva")
        }
        if lower.contains("admit card") || lower.contains("hall ticket") {
            families.insert("admit_card")
        }
        if lower.contains("timetable") || lower.contains("date sheet") || lower.contains("datesheet") {
            families.insert("timetable")
        }
        return families
    }

    private func hasFollowUpCue(_ lower: String) -> Bool {
        let cues = ["reminder", "postpone", "extend", "prepone", "reschedul", "shifted", "updated date", "new deadline", "last chance", "final reminder", "again"]
        return cues.contains { lower.contains($0) }
    }

    private func inferDateChangeReason(text: String, oldDate: Date?, newDate: Date?) -> String {
        let low = text.lowercased()
        if low.contains("postpone") { return "Postponed" }
        if low.contains("extend") { return "Extended" }
        if low.contains("prepone") || low.contains("moved earlier") { return "Preponed" }
        if low.contains("reschedul") || low.contains("shifted") { return "Rescheduled" }
        if let o = oldDate, let n = newDate {
            if n > o { return "Postponed" }
            if n < o { return "Preponed" }
        }
        return "Updated"
    }

    private func extractCourseCodes(_ text: String) -> Set<String> {
        let pattern = #"\b([A-Za-z]{2,4})[\s\-]?(\d{3})\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var codes: Set<String> = []
        for match in regex.matches(in: text, range: range) {
            if let r1 = Range(match.range(at: 1), in: text),
               let r2 = Range(match.range(at: 2), in: text) {
                codes.insert("\(text[r1].uppercased())\(text[r2])")
            }
        }
        return codes
    }

    private func numberedEventKeys(_ text: String) -> [String: String] {
        let pattern = #"\b(assignment|quiz|lab|unit|test|sessional|practical|module|sheet|sheets|project|tutorial)\s*(?:no\.?\s*|#\s*)?(\d{1,2})\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [:] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var map: [String: String] = [:]
        for match in regex.matches(in: text, range: range) {
            if let nRange = Range(match.range(at: 1), in: text),
               let vRange = Range(match.range(at: 2), in: text) {
                map[text[nRange].lowercased()] = String(text[vRange])
            }
        }
        return map
    }

    private func specificTokens(_ text: String) -> Set<String> {
        let stop: Set<String> = [
            "the", "and", "for", "with", "that", "this", "from", "your", "all", "are",
            "was", "were", "will", "have", "has", "been", "not", "but", "can", "you",
            "dear", "students", "student", "everyone", "class", "please", "kindly",
            "reminder", "urgent", "important", "notice", "update", "announcement",
            "deadline", "due", "date", "now", "new", "earlier", "before", "after",
            "postponed", "extended", "rescheduled", "preponed", "shifted", "updated",
            "submit", "submitted", "submission", "tomorrow", "today", "tonight",
            "again", "final", "last", "time", "morning", "evening", "afternoon",
            "regarding", "note", "info", "check", "portal", "here", "there", "also",
            "marks", "mark", "list", "sheet", "file", "pdf", "attached", "shared",
            "required", "must", "only", "both", "bring", "fill", "out", "form",
            "carefully", "details", "name", "roll", "section", "email", "faculty",
            "jan", "january", "feb", "february", "mar", "march", "apr", "april",
            "may", "jun", "june", "jul", "july", "aug", "august", "sep", "sept",
            "september", "oct", "october", "nov", "november", "dec", "december"
        ]
        return Set(
            text.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 3 && !stop.contains($0) }
        )
    }

    private func normalizedRawMessage(_ raw: String) -> String {
        raw.lowercased()
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func normalizedDue(_ due: String?) -> String? {
        guard let trimmed = due?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              !trimmed.lowercased().hasPrefix("upcoming") else {
            return nil
        }
        return trimmed
    }
}
