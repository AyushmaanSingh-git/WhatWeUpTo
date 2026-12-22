import Foundation

public struct LocalExtractor: Sendable {
    public init() {}

    public func extract(from classified: [FilteredMessage]) -> AnalysisReport {
        let signals = classified.filter { $0.decision == .signal }
        let noise = classified.filter { $0.decision == .noise }

        var todos: [TodoItem] = []
        var deadlines: [DeadlineItem] = []
        var updates: [ClassUpdate] = []
        var materials: [StudyMaterial] = []
        var feedItems: [FeedItem] = []

        for item in signals {
            let msg = item.message
            let text = msg.text
            let lower = text.lowercased()
            let subject = detectSubject(text)
            var messageCreatedDeadlineOrTodo = false

            // 1. Study Material extraction (URLs and attachments)
            for url in msg.urls {
                let type = detectMaterialType(url: url, text: lower)
                let title = buildMaterialTitle(urlOrFile: url, text: text, subject: subject, fallbackType: type)
                let matID = "mat-\(stableKey("\(url)|\(subject)"))"
                let note = compactSummary(text, maxLength: 140)
                materials.append(StudyMaterial(
                    id: matID,
                    title: title,
                    subject: subject,
                    materialType: type,
                    urlOrAttachment: url,
                    contextNote: note,
                    sourceGroup: msg.group,
                    sharedBy: msg.sender,
                    timestamp: msg.timestamp
                ))
                feedItems.append(FeedItem(
                    id: matID,
                    kind: .material,
                    title: title,
                    details: note,
                    subject: subject,
                    priority: .medium,
                    urlOrAttachment: url,
                    groupName: msg.groupName,
                    groupKind: msg.group,
                    sender: msg.sender,
                    timestamp: msg.timestamp
                ))
            }

            for file in msg.attachments {
                let type = detectMaterialType(url: file, text: lower)
                let matID = "mat-\(stableKey("\(file)|\(subject)"))"
                let note = compactSummary(text, maxLength: 140)
                materials.append(StudyMaterial(
                    id: matID,
                    title: file,
                    subject: subject,
                    materialType: type,
                    urlOrAttachment: file,
                    contextNote: note,
                    sourceGroup: msg.group,
                    sharedBy: msg.sender,
                    timestamp: msg.timestamp
                ))
                feedItems.append(FeedItem(
                    id: matID,
                    kind: .material,
                    title: file,
                    details: note,
                    subject: subject,
                    priority: .medium,
                    urlOrAttachment: file,
                    groupName: msg.groupName,
                    groupKind: msg.group,
                    sender: msg.sender,
                    timestamp: msg.timestamp
                ))
            }

            // 2. Deadlines extraction
            let dueInfo = extractDueDate(from: text, relativeTo: msg.timestamp)
            if isDeadlineMessage(lower, hasResolvedDate: dueInfo.date != nil) {
                let category = detectDeadlineCategory(lower)
                let priority = detectPriority(lower, group: msg.group, isDeadline: true)
                let title = buildCleanTitle(text, prefixHint: subject == "General" ? nil : subject)
                let dlID = "dl-\(stableKey("\(subject)|\(category)|\(dueInfo.dueText)|\(title.prefix(32))"))"
                let excerpt = compactSummary(text, maxLength: 180)
                deadlines.append(DeadlineItem(
                    id: dlID,
                    title: title,
                    subject: subject,
                    dueText: dueInfo.dueText,
                    dueDate: dueInfo.date,
                    category: category,
                    priority: priority,
                    sourceGroup: msg.group,
                    sourceExcerpt: excerpt
                ))
                feedItems.append(FeedItem(
                    id: dlID,
                    kind: .deadline,
                    title: title,
                    details: excerpt,
                    subject: subject,
                    priority: priority,
                    dueText: dueInfo.dueText,
                    dueDate: dueInfo.date,
                    groupName: msg.groupName,
                    groupKind: msg.group,
                    sender: msg.sender,
                    timestamp: msg.timestamp
                ))
                messageCreatedDeadlineOrTodo = true
            }

            // 3. To-Do extraction
            if isTodoMessage(lower) {
                let priority = detectPriority(lower, group: msg.group, isDeadline: false)
                let iso = dueInfo.date.map { ISO8601DateFormatter().string(from: $0) }
                let title = buildCleanTitle(text, prefixHint: subject == "General" ? nil : subject)
                let todoID = "todo-\(stableKey("\(subject)|\(title.prefix(40))"))"
                let details = compactSummary(text, maxLength: 180)
                todos.append(TodoItem(
                    id: todoID,
                    title: title,
                    details: details,
                    subject: subject,
                    priority: priority,
                    dueDateISO: iso,
                    isCompleted: false,
                    sourceGroup: msg.group,
                    sender: msg.sender,
                    createdAt: msg.timestamp
                ))
                if !messageCreatedDeadlineOrTodo {
                    feedItems.append(FeedItem(
                        id: todoID,
                        kind: .todo,
                        title: title,
                        details: details,
                        subject: subject,
                        priority: priority,
                        dueText: dueInfo.date != nil ? dueInfo.dueText : nil,
                        dueDate: dueInfo.date,
                        groupName: msg.groupName,
                        groupKind: msg.group,
                        sender: msg.sender,
                        timestamp: msg.timestamp
                    ))
                    messageCreatedDeadlineOrTodo = true
                }
            }

            // 4. Updates Menu extraction
            if isUpdateMessage(lower, group: msg.group, hasAttachments: !msg.attachments.isEmpty) {
                let category = detectUpdateCategory(lower)
                let title = buildCleanTitle(text, prefixHint: category)
                let updID = "upd-\(stableKey("\(category)|\(subject)|\(title.prefix(36))"))"
                let summary = compactSummary(text, maxLength: 220)
                updates.append(ClassUpdate(
                    id: updID,
                    title: title,
                    summary: summary,
                    category: category,
                    subject: subject,
                    sourceGroup: msg.group,
                    sender: msg.sender,
                    timestamp: msg.timestamp,
                    isImportant: msg.group == .official || item.score >= 5
                ))
                if !messageCreatedDeadlineOrTodo {
                    feedItems.append(FeedItem(
                        id: updID,
                        kind: .update,
                        title: title,
                        details: summary,
                        subject: subject,
                        priority: msg.group == .official ? .high : .medium,
                        groupName: msg.groupName,
                        groupKind: msg.group,
                        sender: msg.sender,
                        timestamp: msg.timestamp
                    ))
                }
            }
        }

        let officialCount = classified.filter { $0.message.group == .official }.count
        let unofficialCount = classified.filter { $0.message.group == .unofficial }.count
        let unofficialNoise = noise.filter { $0.message.group == .unofficial }.count

        let stats = AnalysisStats(
            totalMessages: classified.count,
            officialMessages: officialCount,
            unofficialMessages: unofficialCount,
            signalMessages: signals.count,
            noiseDropped: noise.count,
            unofficialNoiseDropped: unofficialNoise,
            providerUsed: LLMProvider.localOnly.displayName,
            lastAnalyzedAt: Date()
        )

        return AnalysisReport(
            feedItems: deduplicateFeedItems(feedItems).sorted {
                if $0.priority != $1.priority { return $0.priority > $1.priority }
                return $0.timestamp > $1.timestamp
            },
            todos: deduplicateTodos(todos).sorted { $0.priority > $1.priority },
            deadlines: deduplicateDeadlines(deadlines).sorted {
                ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture)
            },
            updates: deduplicateUpdates(updates).sorted { $0.timestamp > $1.timestamp },
            studyMaterials: deduplicateMaterials(materials).sorted { $0.timestamp > $1.timestamp },
            droppedNoiseSamples: Array(noise.prefix(40)),
            keptSignalSamples: Array(signals.prefix(40)),
            stats: stats,
            processedMessageIDs: Set(classified.map(\.message.id))
        )
    }

    public func detectSubject(_ text: String) -> String {
        let lower = text.lowercased()
        let subjectRules: [(String, [(String, Int)])] = [
            ("DBMS", [("dbms", 5), ("database", 4), ("sql", 4), ("normalization", 4), ("er diagram", 4), ("b+ tree", 4), ("transaction", 3)]),
            ("DSA", [("dsa", 5), ("data structure", 4), ("algorithm", 4), ("dijkstra", 4), ("avl", 4), ("linked list", 3), ("binary tree", 3), ("graph", 2)]),
            ("Operating Systems", [("operating systems", 5), ("operating system", 5), ("os", 4), ("deadlock", 4), ("scheduling", 3), ("semaphore", 4)]),
            ("Computer Networks", [("computer networks", 5), ("computer network", 5), ("cn", 4), ("tcp", 3), ("udp", 3), ("osi", 3), ("routing", 3)]),
            ("AI / ML", [("machine learning", 5), ("ml", 4), ("ai", 3), ("neural", 4), ("deep learning", 4), ("regression", 3), ("pytorch", 4)]),
            ("Mathematics", [("math", 4), ("calculus", 4), ("linear algebra", 4), ("probability", 3), ("statistics", 3), ("discrete", 3)]),
            ("Software Eng", [("software engineering", 5), ("sdlc", 4), ("uml", 4), ("agile", 3)]),
            ("Web Dev", [("web dev", 5), ("react", 4), ("html", 3), ("css", 3), ("javascript", 4), ("backend", 3)])
        ]

        var bestSubject = "General"
        var bestScore = 0

        for (subject, cues) in subjectRules {
            var score = 0
            for (cue, weight) in cues {
                if matchesWord(cue, in: lower) {
                    score += weight
                }
            }
            if score > bestScore {
                bestScore = score
                bestSubject = subject
            }
        }
        return bestSubject
    }

    private func matchesWord(_ needle: String, in haystack: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: needle)
        let pattern = "\\b\(escaped)\\b"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return haystack.contains(needle)
        }
        let range = NSRange(haystack.startIndex..<haystack.endIndex, in: haystack)
        return regex.firstMatch(in: haystack, range: range) != nil
    }

    private func detectMaterialType(url: String, text: String) -> String {
        let lower = url.lowercased()
        if lower.contains(".pdf") || text.contains("pdf") { return "PDF" }
        if lower.contains(".ppt") || text.contains("slides") || text.contains("ppt") { return "Slides" }
        if lower.contains("drive.google") || lower.contains("onedrive") || lower.contains("dropbox") { return "Drive" }
        if lower.contains("youtube.com") || lower.contains("youtu.be") { return "Video" }
        if text.contains("pyq") || text.contains("question paper") { return "PYQ" }
        if text.contains("notes") || lower.contains("notion.so") || lower.contains("docs.google") { return "Notes" }
        if lower.contains("github.com") { return "Code" }
        return "Link"
    }

    private func buildMaterialTitle(urlOrFile: String, text: String, subject: String, fallbackType: String) -> String {
        let cleaned = text
            .replacingOccurrences(of: urlOrFile, with: "")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":-")))
        if cleaned.count >= 6 {
            return compactSummary(cleaned, maxLength: 68)
        }
        if let parsed = URL(string: urlOrFile), let host = parsed.host {
            return "\(subject) \(fallbackType) (\(host))"
        }
        return "\(subject) \(fallbackType)"
    }

    private func isDeadlineMessage(_ lower: String, hasResolvedDate: Bool) -> Bool {
        // Never treat "due to projector maintenance" as a submission deadline
        let sanitized = lower.replacingOccurrences(of: "due to ", with: "")
        let strongDeadlineCues = [
            "deadline", "last date", "due on", "due by", "due:",
            "extended to", "postponed to", "rescheduled to",
            "by 11:59", "before 11:59", "submit by", "submission"
        ]
        if strongDeadlineCues.contains(where: { sanitized.contains($0) }) {
            return true
        }

        let timedEventCues = ["assignment", "quiz", "viva", "midsem", "endsem", "exam", "lab ", "form", "register"]
        return hasResolvedDate && timedEventCues.contains(where: { sanitized.contains($0) })
    }

    private func isTodoMessage(_ lower: String) -> Bool {
        let cues = ["submit", "upload", "fill", "register", "bring", "complete", "prepare", "download", "sign up", "mandatory", "compulsory", "make sure", "don't forget", "dont forget", "assignment", "hall ticket"]
        return cues.contains { lower.contains($0) }
    }

    private func isUpdateMessage(_ lower: String, group: GroupKind, hasAttachments: Bool) -> Bool {
        if hasAttachments && lower.hasPrefix("<attached:") {
            return false
        }
        let updateCues = ["cancelled", "canceled", "postponed", "rescheduled", "preponed", "shifted", "room", "venue", "timetable", "schedule", "notice", "announcement", "syllabus", "attendance", "sir said", "ma'am said", "mam said", "hall ticket", "admit card", "important", "class at", "extra class", "no class", "extended"]
        if updateCues.contains(where: { lower.contains($0) }) {
            return true
        }
        return group == .official && lower.count > 25
    }

    private func detectDeadlineCategory(_ lower: String) -> String {
        if lower.contains("midsem") || lower.contains("endsem") || lower.contains("exam") { return "Exam" }
        if lower.contains("viva") { return "Viva" }
        if lower.contains("quiz") { return "Quiz" }
        if lower.contains("lab") || lower.contains("practical") { return "Lab" }
        if lower.contains("form") || lower.contains("register") { return "Admin" }
        return "Assignment"
    }

    private func detectUpdateCategory(_ lower: String) -> String {
        if lower.contains("cancelled") || lower.contains("canceled") || lower.contains("postponed") || lower.contains("rescheduled") || lower.contains("preponed") || lower.contains("no class") || lower.contains("extra class") {
            return "Schedule"
        }
        if lower.contains("room") || lower.contains("venue") || lower.contains("shifted") {
            return "Venue"
        }
        if lower.contains("exam") || lower.contains("midsem") || lower.contains("endsem") || lower.contains("syllabus") || lower.contains("viva") || lower.contains("hall ticket") || lower.contains("timetable") {
            return "Exam Info"
        }
        if lower.contains("sir said") || lower.contains("ma'am said") || lower.contains("mam said") || lower.contains("tip") {
            return "Class Tip"
        }
        return "Notice"
    }

    private func detectPriority(_ lower: String, group: GroupKind, isDeadline: Bool) -> Priority {
        if lower.contains("urgent") || lower.contains("mandatory") || lower.contains("today") || lower.contains("tonight") || lower.contains("endsem") || lower.contains("midsem") || lower.contains("cancelled") {
            return .critical
        }
        if isDeadline || lower.contains("tomorrow") || lower.contains("deadline") || group == .official {
            return .high
        }
        return .medium
    }

    public func extractDueDate(from text: String, relativeTo referenceDate: Date) -> (dueText: String, date: Date?) {
        let lower = text.lowercased()
        let cal = Calendar.current

        // 1) Explicit date like "15 Dec" or "15th December" (check explicit dates BEFORE relative words)
        let monthPattern = #"\b(\d{1,2})(?:st|nd|rd|th)?\s+(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\b"#
        if let regex = try? NSRegularExpression(pattern: monthPattern, options: .caseInsensitive) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            if let match = regex.firstMatch(in: text, range: range),
               let fullRange = Range(match.range, in: text),
               let dayRange = Range(match.range(at: 1), in: text),
               let monRange = Range(match.range(at: 2), in: text) {
                let snippet = String(text[fullRange])
                let day = Int(text[dayRange]) ?? 1
                let mon = monthNumber(String(text[monRange]))
                var comps = cal.dateComponents([.year], from: referenceDate)
                comps.month = mon
                comps.day = day
                comps.hour = 23
                comps.minute = 59
                if let resolved = cal.date(from: comps) {
                    return (snippet, resolved)
                }
                return (snippet, nil)
            }
        }

        // 2) Slash date like 18/12 or 18/12/2026
        let slashPattern = #"\b(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?\b"#
        if let regex = try? NSRegularExpression(pattern: slashPattern) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            if let match = regex.firstMatch(in: text, range: range),
               let fullRange = Range(match.range, in: text),
               let dRange = Range(match.range(at: 1), in: text),
               let mRange = Range(match.range(at: 2), in: text) {
                let snippet = String(text[fullRange])
                let day = Int(text[dRange]) ?? 1
                let month = Int(text[mRange]) ?? 1
                var comps = cal.dateComponents([.year], from: referenceDate)
                if match.range(at: 3).location != NSNotFound, let yRange = Range(match.range(at: 3), in: text) {
                    let yVal = Int(text[yRange]) ?? (comps.year ?? 2026)
                    comps.year = yVal < 100 ? 2000 + yVal : yVal
                }
                comps.month = month
                comps.day = day
                comps.hour = 23
                comps.minute = 59
                return (snippet, cal.date(from: comps))
            }
        }

        // 3) Relative days
        if lower.contains("tonight") || lower.contains("today") {
            let eod = cal.date(bySettingHour: 23, minute: 59, second: 0, of: referenceDate)
            return (lower.contains("tonight") ? "Tonight" : "Today", eod)
        }
        if lower.contains("tomorrow") {
            let tomorrow = cal.date(byAdding: .day, value: 1, to: referenceDate) ?? referenceDate
            let eod = cal.date(bySettingHour: 23, minute: 59, second: 0, of: tomorrow)
            return ("Tomorrow", eod)
        }

        // 4) Weekday match
        let weekdays: [(String, Int)] = [
            ("sunday", 1), ("monday", 2), ("tuesday", 3), ("wednesday", 4),
            ("thursday", 5), ("friday", 6), ("saturday", 7)
        ]
        for (name, targetWeekday) in weekdays where lower.contains(name) {
            let next = nextWeekday(targetWeekday, after: referenceDate)
            return (name.capitalized, next)
        }

        return ("Upcoming / Check message", nil)
    }

    private func nextWeekday(_ weekday: Int, after date: Date) -> Date {
        let cal = Calendar.current
        let current = cal.component(.weekday, from: date)
        var delta = weekday - current
        if delta <= 0 { delta += 7 }
        let target = cal.date(byAdding: .day, value: delta, to: date) ?? date
        return cal.date(bySettingHour: 23, minute: 59, second: 0, of: target) ?? target
    }

    private func monthNumber(_ abbr: String) -> Int {
        switch abbr.lowercased().prefix(3) {
        case "jan": return 1
        case "feb": return 2
        case "mar": return 3
        case "apr": return 4
        case "may": return 5
        case "jun": return 6
        case "jul": return 7
        case "aug": return 8
        case "sep": return 9
        case "oct": return 10
        case "nov": return 11
        case "dec": return 12
        default: return 1
        }
    }

    private func buildCleanTitle(_ text: String, prefixHint: String?) -> String {
        let singleLine = text.replacingOccurrences(of: "\n", with: " ")
        let withoutURLs = singleLine.replacingOccurrences(
            of: #"https?://\S+"#,
            with: "",
            options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        let base = withoutURLs.isEmpty ? singleLine : withoutURLs
        let sentences = base
            .components(separatedBy: CharacterSet(charactersIn: ".!?"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let greetingPrefixes = ["good morning", "good afternoon", "good evening", "hi everyone", "hello everyone", "hey guys", "hi class", "hello class", "update"]
        let chosen = sentences.first { sentence in
            let low = sentence.lowercased()
            return !greetingPrefixes.contains(where: { low == $0 || low.hasPrefix("\($0) ") }) || sentences.count == 1
        } ?? sentences.first ?? base

        let clipped = compactSummary(chosen, maxLength: 76)
        if let prefix = prefixHint, !clipped.lowercased().contains(prefix.lowercased()) {
            return "[\(prefix)] \(clipped)"
        }
        return clipped
    }

    private func compactSummary(_ text: String, maxLength: Int) -> String {
        let cleaned = text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.count <= maxLength { return cleaned }
        let idx = cleaned.index(cleaned.startIndex, offsetBy: max(0, maxLength - 3))
        return String(cleaned[..<idx]) + "..."
    }

    private func deduplicateTodos(_ items: [TodoItem]) -> [TodoItem] {
        var seen: [String: TodoItem] = [:]
        for item in items {
            if let existing = seen[item.id] {
                if item.sourceGroup == .official && existing.sourceGroup == .unofficial {
                    seen[item.id] = item
                }
            } else {
                seen[item.id] = item
            }
        }
        return Array(seen.values)
    }

    private func deduplicateDeadlines(_ items: [DeadlineItem]) -> [DeadlineItem] {
        var seen: [String: DeadlineItem] = [:]
        for item in items {
            if let existing = seen[item.id] {
                if item.sourceGroup == .official && existing.sourceGroup == .unofficial {
                    seen[item.id] = item
                }
            } else {
                seen[item.id] = item
            }
        }
        return Array(seen.values)
    }

    private func deduplicateUpdates(_ items: [ClassUpdate]) -> [ClassUpdate] {
        var seen: [String: ClassUpdate] = [:]
        for item in items {
            if let existing = seen[item.id] {
                if item.sourceGroup == .official && existing.sourceGroup == .unofficial {
                    seen[item.id] = item
                }
            } else {
                seen[item.id] = item
            }
        }
        return Array(seen.values)
    }

    private func deduplicateMaterials(_ items: [StudyMaterial]) -> [StudyMaterial] {
        var seen: [String: StudyMaterial] = [:]
        for item in items {
            seen[item.urlOrAttachment.lowercased()] = seen[item.urlOrAttachment.lowercased()] ?? item
        }
        return Array(seen.values)
    }

    private func deduplicateFeedItems(_ items: [FeedItem]) -> [FeedItem] {
        var seen: [String: FeedItem] = [:]
        for item in items {
            if let existing = seen[item.id] {
                if item.groupKind == .official && existing.groupKind == .unofficial {
                    seen[item.id] = item
                }
            } else {
                seen[item.id] = item
            }
        }
        return Array(seen.values)
    }

    private func stableKey(_ raw: String) -> String {
        WhatsAppParser().stableHash(raw.lowercased())
    }
}
