import Foundation

public struct WhatsAppParser: Sendable {
    public init() {}

    public func parse(_ content: String, group: GroupKind) -> [ChatMessage] {
        let normalized = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{200E}", with: "")
            .replacingOccurrences(of: "\u{200F}", with: "")

        let lines = normalized.components(separatedBy: "\n")
        var rawRecords: [(rawTimestamp: String, date: Date, sender: String, text: String, isSystem: Bool)] = []

        for line in lines {
            if let header = matchMessageHeader(line) {
                rawRecords.append((
                    rawTimestamp: header.rawTimestamp,
                    date: parseDate(header.rawTimestamp) ?? Date(),
                    sender: header.sender,
                    text: header.body,
                    isSystem: header.isSystem
                ))
            } else if !rawRecords.isEmpty {
                let trimmed = line.trimmingCharacters(in: .newlines)
                if !trimmed.isEmpty {
                    rawRecords[rawRecords.count - 1].text += "\n" + trimmed
                }
            }
        }

        return rawRecords.compactMap { record in
            let cleanText = record.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanText.isEmpty else { return nil }
            let urls = extractURLs(from: cleanText)
            let attachments = extractAttachments(from: cleanText)
            let id = stableHash("\(group.rawValue)|\(record.rawTimestamp)|\(record.sender)|\(cleanText)")
            return ChatMessage(
                id: id,
                timestamp: record.date,
                rawTimestamp: record.rawTimestamp,
                sender: record.sender,
                text: cleanText,
                group: group,
                isSystemMessage: record.isSystem || isKnownSystemNotice(cleanText),
                urls: urls,
                attachments: attachments
            )
        }
    }

    private struct HeaderMatch {
        let rawTimestamp: String
        let sender: String
        let body: String
        let isSystem: Bool
    }

    private func matchMessageHeader(_ line: String) -> HeaderMatch? {
        // 1) iOS format: [DD/MM/YY, HH:MM:SS AM] Sender: message
        let iosPattern = #"^\[(\d{1,2}/\d{1,2}/\d{2,4},\s*\d{1,2}:\d{2}(?::\d{2})?(?:\s*[APap][Mm])?)\]\s+(.+)$"#
        if let match = firstRegexMatch(pattern: iosPattern, in: line), match.count == 3 {
            return splitSenderAndBody(rawTimestamp: match[1], remainder: match[2])
        }

        // 2) Android format: DD/MM/YYYY, HH:MM pm - Sender: message
        let androidPattern = #"^(\d{1,2}/\d{1,2}/\d{2,4},\s*\d{1,2}:\d{2}(?::\d{2})?(?:\s*[APap][Mm])?)\s+-\s+(.+)$"#
        if let match = firstRegexMatch(pattern: androidPattern, in: line), match.count == 3 {
            return splitSenderAndBody(rawTimestamp: match[1], remainder: match[2])
        }

        return nil
    }

    private func splitSenderAndBody(rawTimestamp: String, remainder: String) -> HeaderMatch {
        if let colonIndex = remainder.firstIndex(of: ":") {
            let sender = String(remainder[..<colonIndex]).trimmingCharacters(in: .whitespaces)
            let bodyStart = remainder.index(after: colonIndex)
            let body = String(remainder[bodyStart...]).trimmingCharacters(in: .whitespaces)
            if !sender.isEmpty && sender.count <= 80 {
                return HeaderMatch(rawTimestamp: rawTimestamp, sender: sender, body: body, isSystem: false)
            }
        }
        return HeaderMatch(rawTimestamp: rawTimestamp, sender: "System", body: remainder, isSystem: true)
    }

    private func firstRegexMatch(pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let result = regex.firstMatch(in: text, range: range) else { return nil }
        var groups: [String] = []
        for idx in 0..<result.numberOfRanges {
            let nsRange = result.range(at: idx)
            if let swiftRange = Range(nsRange, in: text) {
                groups.append(String(text[swiftRange]))
            } else {
                groups.append("")
            }
        }
        return groups
    }

    private func parseDate(_ raw: String) -> Date? {
        let formats = [
            "dd/MM/yy, HH:mm:ss",
            "dd/MM/yyyy, HH:mm:ss",
            "dd/MM/yy, h:mm:ss a",
            "dd/MM/yyyy, h:mm:ss a",
            "dd/MM/yy, HH:mm",
            "dd/MM/yyyy, HH:mm",
            "dd/MM/yy, h:mm a",
            "dd/MM/yyyy, h:mm a",
            "MM/dd/yy, h:mm:ss a",
            "MM/dd/yyyy, h:mm:ss a",
            "MM/dd/yy, h:mm a",
            "MM/dd/yyyy, h:mm a"
        ]

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current

        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: raw) {
                return date
            }
        }
        return nil
    }

    private func isKnownSystemNotice(_ text: String) -> Bool {
        let lower = text.lowercased()
        let markers = [
            "messages and calls are end-to-end encrypted",
            "created group",
            "added you",
            "changed the subject",
            "changed this group's icon",
            "joined using this group's invite link",
            "this message was deleted",
            "you deleted this message"
        ]
        return markers.contains { lower.contains($0) }
    }

    public func extractURLs(from text: String) -> [String] {
        let pattern = #"https?://[^\s<>\]\)\"']+"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard let swiftRange = Range(match.range, in: text) else { return nil }
            var url = String(text[swiftRange])
            while let last = url.last, [".", ",", ";", "!", "?"].contains(last) {
                url.removeLast()
            }
            return url
        }
    }

    public func extractAttachments(from text: String) -> [String] {
        var found: [String] = []
        let patterns = [
            #"<attached:\s*([^>]+)>"#,
            #"([^\n]+\.(?:pdf|pptx|ppt|docx|doc|xlsx|csv|zip|txt|md))\s*\(file attached\)"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in regex.matches(in: text, range: range) {
                if match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: text) {
                    found.append(String(text[r]).trimmingCharacters(in: .whitespaces))
                }
            }
        }
        return found
    }

    public func stableHash(_ input: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in input.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return String(format: "%016llx", hash)
    }
}
