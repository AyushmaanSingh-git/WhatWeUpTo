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
                    fullMessage: text,
                    subject: subject,
                    priority: .medium,
                    tone: .normal,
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
                    fullMessage: text,
                    subject: subject,
                    priority: .medium,
                    tone: .normal,
                    urlOrAttachment: file,
                    groupName: msg.groupName,
                    groupKind: msg.group,
                    sender: msg.sender,
                    timestamp: msg.timestamp
                ))
            }

            // 2. Deadlines extraction
            let tone = detectTone(text, lower: lower)
            let dueInfo = extractDueDate(from: text, relativeTo: msg.timestamp)
            if isDeadlineMessage(lower, hasResolvedDate: dueInfo.date != nil) {
                let category = detectDeadlineCategory(lower)
                let priority = detectPriority(lower, tone: tone, isDeadline: true)
                let title = buildCleanTitle(text, attachments: msg.attachments, prefixHint: nil)
                let dlID = "dl-\(stableKey("\(subject)|\(category)|\(dueInfo.dueText)|\(title.prefix(32))"))"
                let excerpt = compactSummary(cleanMessageBody(text), maxLength: 180)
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
                    fullMessage: text,
                    subject: subject,
                    priority: priority,
                    tone: tone,
                    dueText: dueInfo.date != nil ? dueInfo.dueText : nil,
                    dueDate: dueInfo.date,
                    dueBasis: dueInfo.basis,
                    urlOrAttachment: msg.attachments.first ?? msg.urls.first,
                    groupName: msg.groupName,
                    groupKind: msg.group,
                    sender: msg.sender,
                    timestamp: msg.timestamp
                ))
                messageCreatedDeadlineOrTodo = true
            }

            // 3. To-Do extraction
            if isTodoMessage(lower) {
                let priority = detectPriority(lower, tone: tone, isDeadline: false)
                let iso = dueInfo.date.map { ISO8601DateFormatter().string(from: $0) }
                let title = buildCleanTitle(text, attachments: msg.attachments, prefixHint: nil)
                let todoID = "todo-\(stableKey("\(subject)|\(title.prefix(40))"))"
                let details = compactSummary(cleanMessageBody(text), maxLength: 180)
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
                        fullMessage: text,
                        subject: subject,
                        priority: priority,
                        tone: tone,
                        dueText: dueInfo.date != nil ? dueInfo.dueText : nil,
                        dueDate: dueInfo.date,
                        dueBasis: dueInfo.basis,
                        urlOrAttachment: msg.attachments.first ?? msg.urls.first,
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
                let title = buildCleanTitle(text, attachments: msg.attachments, prefixHint: nil)
                let updID = "upd-\(stableKey("\(category)|\(subject)|\(title.prefix(36))"))"
                let summary = compactSummary(cleanMessageBody(text), maxLength: 220)
                let priority = detectPriority(lower, tone: tone, isDeadline: false)
                updates.append(ClassUpdate(
                    id: updID,
                    title: title,
                    summary: summary,
                    category: category,
                    subject: subject,
                    sourceGroup: msg.group,
                    sender: msg.sender,
                    timestamp: msg.timestamp,
                    isImportant: tone == .strict
                ))
                if !messageCreatedDeadlineOrTodo {
                    feedItems.append(FeedItem(
                        id: updID,
                        kind: .update,
                        title: title,
                        details: summary,
                        fullMessage: text,
                        subject: subject,
                        priority: priority,
                        tone: tone,
                        dueText: dueInfo.date != nil ? dueInfo.dueText : nil,
                        dueDate: dueInfo.date,
                        dueBasis: dueInfo.basis,
                        urlOrAttachment: msg.attachments.first ?? msg.urls.first,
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
            feedItems: EventConsolidator().consolidate(deduplicateFeedItems(feedItems)),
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

    public func detectTone(_ text: String, lower: String) -> MessageTone {
        let strictCues = [
            "mandatory", "compulsory", "strictly", "directed to", "required to",
            "must submit", "must attend", "must report", "must bring", "must complete",
            "no extension", "no sheets will be", "will not be accepted", "not be entertained",
            "final reminder", "last chance", "last date", "close this form",
            "marks will be deducted", "zero marks", "warning", "failing which",
            "debarred", "disqualified", "urgent", "immediately", "asap",
            "be on time", "strict action", "cancelled", "canceled", "postponed",
            "midsem", "endsem", "mid-term", "end-term", "practical exam", "admit card", "hall ticket"
        ]
        if strictCues.contains(where: { lower.contains($0) }) {
            return .strict
        }
        // Check forceful all-caps words (e.g. MANDATORY, URGENT, REQUIRED, STRICTLY, COMPULSORY, FINAL)
        let loudWords = ["MANDATORY", "URGENT", "STRICTLY", "COMPULSORY", "REQUIRED", "FINAL", "DIRECTED", "ATTENTION", "WARNING"]
        if loudWords.contains(where: { text.contains($0) }) {
            return .strict
        }
        if text.contains("!!") {
            return .strict
        }
        return .normal
    }

    private func detectPriority(_ lower: String, tone: MessageTone, isDeadline: Bool) -> Priority {
        if tone == .strict {
            if lower.contains("urgent") || lower.contains("mandatory") || lower.contains("strictly") || lower.contains("last chance") || lower.contains("final reminder") || lower.contains("no sheets will be") || lower.contains("will not be accepted") || lower.contains("endsem") || lower.contains("midsem") || lower.contains("cancelled") || lower.contains("debarred") {
                return .critical
            }
            return .high
        }
        return isDeadline ? .medium : .low
    }

    public func extractDueDate(from text: String, relativeTo referenceDate: Date) -> (dueText: String, date: Date?, basis: String?) {
        let lower = text.lowercased()
        let cal = Calendar.current
        let sentLabel = formatShortDate(referenceDate)

        // 1) Explicit slash date like 26/12/2026 or 03/12/2026 (strict valid day/month bounds)
        let slashPattern = #"(?<![/\d])(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?(?![/\d])"#
        if let regex = try? NSRegularExpression(pattern: slashPattern) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in regex.matches(in: text, range: range) {
                guard let dRange = Range(match.range(at: 1), in: text),
                      let mRange = Range(match.range(at: 2), in: text),
                      let day = Int(text[dRange]),
                      let month = Int(text[mRange]),
                      (1...31).contains(day),
                      (1...12).contains(month) else { continue }
                var comps = cal.dateComponents([.year], from: referenceDate)
                if match.range(at: 3).location != NSNotFound, let yRange = Range(match.range(at: 3), in: text) {
                    let yVal = Int(text[yRange]) ?? (comps.year ?? 2026)
                    comps.year = yVal < 100 ? 2000 + yVal : yVal
                }
                comps.month = month
                comps.day = day
                comps.hour = 23
                comps.minute = 59
                if let resolved = cal.date(from: comps) {
                    return (formatShortDate(resolved), resolved, nil)
                }
            }
        }

        // 2) Explicit month-name date like "12 December 2026" or "7 Dec"
        // Strict full/abbreviated month names (never matches words like "2 decisions")
        let monthPattern = #"\b(\d{1,2})(?:st|nd|rd|th)?\s+(january|jan|february|feb|march|mar|april|apr|may|june|jun|july|jul|august|aug|september|sept|sep|october|oct|november|nov|december|dec)(?:\s+(\d{4}))?\b"#
        if let regex = try? NSRegularExpression(pattern: monthPattern, options: .caseInsensitive) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in regex.matches(in: text, range: range) {
                guard let dayRange = Range(match.range(at: 1), in: text),
                      let monRange = Range(match.range(at: 2), in: text),
                      let day = Int(text[dayRange]),
                      (1...31).contains(day) else { continue }
                let mon = monthNumber(String(text[monRange]))
                var comps = cal.dateComponents([.year], from: referenceDate)
                if match.range(at: 3).location != NSNotFound, let yRange = Range(match.range(at: 3), in: text), let year = Int(text[yRange]) {
                    comps.year = year
                }
                comps.month = mon
                comps.day = day
                comps.hour = 23
                comps.minute = 59
                if let resolved = cal.date(from: comps) {
                    return (formatShortDate(resolved), resolved, nil)
                }
            }
        }

        // 3) Relative days — ALWAYS resolved relative to when the message was SENT (`referenceDate`),
        //    never relative to when the app opens or syncs.
        if lower.contains("day after tomorrow") {
            let target = cal.date(byAdding: .day, value: 2, to: referenceDate) ?? referenceDate
            let eod = cal.date(bySettingHour: 23, minute: 59, second: 0, of: target) ?? target
            return (formatShortDate(eod), eod, "From \"day after tomorrow\" (message sent \(sentLabel))")
        }
        if matchesWord("tomorrow", in: lower) || matchesWord("tmrw", in: lower) || matchesWord("tmr", in: lower) {
            let target = cal.date(byAdding: .day, value: 1, to: referenceDate) ?? referenceDate
            let eod = cal.date(bySettingHour: 23, minute: 59, second: 0, of: target) ?? target
            let cue = matchesWord("tomorrow", in: lower) ? "tomorrow" : (matchesWord("tmrw", in: lower) ? "tmrw" : "tmr")
            return (formatShortDate(eod), eod, "From \"\(cue)\" (message sent \(sentLabel))")
        }
        if matchesWord("tonight", in: lower) || matchesWord("today", in: lower) {
            let eod = cal.date(bySettingHour: 23, minute: 59, second: 0, of: referenceDate) ?? referenceDate
            let cue = matchesWord("tonight", in: lower) ? "tonight" : "today"
            return (formatShortDate(eod), eod, "From \"\(cue)\" (message sent \(sentLabel))")
        }

        // 4) Weekday names resolved relative to when the message was sent
        let weekdays: [(String, Int)] = [
            ("sunday", 1), ("monday", 2), ("tuesday", 3), ("wednesday", 4),
            ("thursday", 5), ("friday", 6), ("saturday", 7)
        ]
        for (name, targetWeekday) in weekdays where matchesWord(name, in: lower) {
            let next = nextWeekday(targetWeekday, after: referenceDate)
            return (formatShortDate(next), next, "From \"\(name.capitalized)\" (message sent \(sentLabel))")
        }

        return ("Upcoming / Check message", nil, nil)
    }

    private func formatShortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "d MMM yyyy"
        return formatter.string(from: date)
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

    private func cleanMessageBody(_ text: String) -> String {
        var s = text
        s = s.replacingOccurrences(of: #"\[PDF Notice:[^\]]*\]"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\[PDF Attachment:[^\]]*\]"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"<attached:[^>]*>"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[*_~]+"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func buildCleanTitle(_ text: String, attachments: [String] = [], prefixHint: String?) -> String {
        var base = cleanMessageBody(text)
        // Strip leading boilerplate greetings/labels so the heading gets right to the point
        let leadPatterns = [
            #"^(?i)(reminder|urgent|important\s+notice|notice|update|announcement|attention)\s*[!:\-–—]*\s*"#,
            #"^(?i)regarding\s+[^,:\n]{1,30}[,:\-–—]*\s*"#,
            #"^(?i)(dear\s+(students|all|everyone|class)|good\s+(morning|afternoon|evening)|hi\s+(everyone|all|class)|hello\s+(everyone|all|class)|hey\s+guys)\s*[,!:\-–—]*\s*"#,
            #"^(?i)(all\s+students\s+are\s+(hereby\s+)?(informed|directed|requested)\s+(that|to)\s+)"#,
            #"^(?i)(you\s+are\s+(hereby\s+)?(informed|directed|requested)\s+(that|to)\s+)"#,
            #"^(?i)(this\s+is\s+to\s+inform\s+you\s+(that\s+)?)"#,
            #"^(?i)(if\s+anyone\s+hasn'?t\s+)"#
        ]
        for _ in 0..<3 {
            var changed = false
            for pat in leadPatterns {
                if let range = base.range(of: pat, options: .regularExpression), range.lowerBound == base.startIndex {
                    let remainder = String(base[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if remainder.count >= 12 {
                        base = remainder
                        changed = true
                    }
                }
            }
            if !changed { break }
        }

        if base.isEmpty, let firstFile = attachments.first, !firstFile.isEmpty {
            base = firstFile
        }

        // Take the first meaningful clause without breaking on ".pdf" or abbreviations
        let sentenceParts = base
            .replacingOccurrences(of: #"([.!?])\s+(?=[A-Z0-9])"#, with: "$1\n", options: .regularExpression)
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 8 }

        var chosen = sentenceParts.first ?? base
        if chosen.isEmpty { chosen = base }
        if let first = chosen.first, first.isLowercase {
            chosen = first.uppercased() + chosen.dropFirst()
        }

        let clipped = compactSummary(chosen, maxLength: 64)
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
        let limitIdx = cleaned.index(cleaned.startIndex, offsetBy: max(0, maxLength - 1))
        let prefix = String(cleaned[..<limitIdx])
        // Cut on word boundary so headings never end mid-word like "PME-1…"
        if let lastSpace = prefix.lastIndex(of: " "), prefix.distance(from: prefix.startIndex, to: lastSpace) > maxLength / 2 {
            return String(prefix[..<lastSpace]).trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-–—")) + "…"
        }
        return prefix.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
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
