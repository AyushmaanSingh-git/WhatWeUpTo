import Foundation

public struct NoiseFilter: Sendable {
    public init() {}

    public func classify(_ messages: [ChatMessage]) -> [FilteredMessage] {
        messages.map { classifySingle($0) }
    }

    public func classifySingle(_ message: ChatMessage) -> FilteredMessage {
        if message.isSystemMessage {
            return FilteredMessage(message: message, decision: .noise, score: -10, reasons: ["System/encrypted notice"])
        }

        let raw = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = raw.lowercased()

        // Drop obvious omitted media without any accompanying text
        if lower == "<media omitted>" || lower == "image omitted" || lower == "sticker omitted" || lower == "gif omitted" || lower == "audio omitted" || lower == "video omitted" {
            return FilteredMessage(message: message, decision: .noise, score: -8, reasons: ["Omitted media/sticker"])
        }

        if isOnlyEmojiOrPunctuation(raw) {
            return FilteredMessage(message: message, decision: .noise, score: -7, reasons: ["Emoji/reaction only"])
        }

        var score = message.group == .official ? 2 : 0
        var reasons: [String] = []

        if message.group == .official {
            reasons.append("Official group trust (+2)")
        }

        // Strong positive academic / study signals
        if !message.urls.isEmpty {
            let studyHosts = ["drive.google", "docs.google", "notion.so", "github.com", "youtube.com", "youtu.be", "dropbox.com", "onedrive", "classroom.google", "coursera", "nptel", "medium.com", "geeksforgeeks"]
            if message.urls.contains(where: { url in studyHosts.contains { url.lowercased().contains($0) } }) {
                score += 5
                reasons.append("Study/resource link (+5)")
            } else {
                score += 3
                reasons.append("Contains URL (+3)")
            }
        }

        if !message.attachments.isEmpty {
            score += 5
            reasons.append("File attachment (+5)")
        }

        let criticalKeywords: [(String, Int)] = [
            ("deadline", 5), ("due ", 4), ("submit", 4), ("submission", 4),
            ("exam", 5), ("midsem", 5), ("endsem", 5), ("quiz", 4), ("viva", 5),
            ("assignment", 5), ("lab ", 3), ("practical", 4), ("project", 3),
            ("cancelled", 5), ("canceled", 5), ("postponed", 5), ("rescheduled", 5),
            ("preponed", 5), ("shifted to", 4), ("room ", 3), ("venue", 4),
            ("syllabus", 5), ("timetable", 5), ("schedule", 4), ("attendance", 4),
            ("notes", 4), ("slides", 4), ("ppt", 4), ("pdf", 4), ("pyq", 5),
            ("question paper", 5), ("important", 3), ("notice", 4), ("announcement", 4),
            ("prof ", 3), ("professor", 3), ("sir said", 4), ("ma'am said", 4), ("mam said", 4),
            ("hod", 4), ("portal", 3), ("google form", 4), ("register", 3), ("hall ticket", 5),
            ("admit card", 5), ("result", 3), ("marks", 3), ("internal", 3)
        ]

        var matchedKeywords: [String] = []
        for (keyword, weight) in criticalKeywords {
            if lower.contains(keyword) {
                score += weight
                matchedKeywords.append(keyword.trimmingCharacters(in: .whitespaces))
            }
        }
        if !matchedKeywords.isEmpty {
            let preview = matchedKeywords.prefix(4).joined(separator: ", ")
            reasons.append("Academic keywords [\(preview)]")
        }

        // Date / time cues boost relevance when combined with context
        if hasDateOrTimeCue(lower) {
            score += 3
            reasons.append("Date/time cue (+3)")
        }

        // Actionable imperative cues
        let actionCues = ["please fill", "make sure", "don't forget", "dont forget", "bring ", "upload ", "complete ", "mandatory", "compulsory", "last date", "before 11:59", "by tonight", "tomorrow morning"]
        if actionCues.contains(where: { lower.contains($0) }) {
            score += 3
            reasons.append("Actionable instruction (+3)")
        }

        // Negative BS / chatter signals
        let tokens = lower.split { $0.isWhitespace || $0.isNewline }.map(String.init)
        let fillerWords: Set<String> = [
            "ok", "okay", "okk", "okie", "k", "kk", "haan", "ha", "han", "nahi", "na", "nope",
            "yes", "yeah", "yep", "yup", "lol", "lmao", "rofl", "lmfao", "haha", "hahaha",
            "bruh", "bro", "bhai", "yaar", "same", "us", "real", "fr", "ong", "ikr", "+1",
            "gm", "gn", "good", "morning", "night", "bye", "thanks", "thank", "ty", "thx",
            "welcome", "wc", "gg", "nice", "op", "ded", "dead", "wtf", "tf", "kya", "acha",
            "accha", "theek", "thik", "sahi", "mast", "wait", "what", "why", "who", "lolz",
            "happy", "birthday", "hbd", "congrats", "congratulations", "party", "treat"
        ]

        if tokens.count <= 4 && tokens.allSatisfy({ fillerWords.contains($0.trimmingCharacters(in: .punctuationCharacters)) }) {
            score -= 6
            reasons.append("Short chatter/filler (-6)")
        } else if tokens.count <= 2 && message.urls.isEmpty && message.attachments.isEmpty && matchedKeywords.isEmpty {
            score -= 4
            reasons.append("Very short non-academic message (-4)")
        }

        let banterPhrases = [
            "happy birthday", "hbd ", "party kab", "treat kab", "canteen", "chai ", "coffee ",
            "bgmi", "valorant", "fifa", "cricket", "ipl", "match ", "meme", "reel",
            "mass bunk", "bunk kare", "proxy", "bakchodi", "timepass", "bored",
            "sleepy", "hungry", "mess food", "hostel", "wifi down"
        ]
        if banterPhrases.contains(where: { lower.contains($0) }) && matchedKeywords.isEmpty && message.urls.isEmpty {
            score -= 5
            reasons.append("Off-topic banter (-5)")
        }

        // Laugh bursts like "hahahaha" or "😭😭😭"
        if lower.contains("haha") || lower.contains("hehe") || lower.contains("lmao") {
            score -= 3
            reasons.append("Laughter/reaction (-3)")
        }

        let threshold = message.group == .official ? 1 : 3
        let decision: NoiseDecision = score >= threshold ? .signal : .noise
        return FilteredMessage(message: message, decision: decision, score: score, reasons: reasons)
    }

    private func isOnlyEmojiOrPunctuation(_ text: String) -> Bool {
        let stripped = text.unicodeScalars.filter { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar) &&
            !CharacterSet.punctuationCharacters.contains(scalar) &&
            !CharacterSet.symbols.contains(scalar) &&
            !scalar.properties.isEmoji
        }
        return stripped.isEmpty
    }

    private func hasDateOrTimeCue(_ lower: String) -> Bool {
        let patterns = [
            #"\b\d{1,2}(?:st|nd|rd|th)?\s+(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)\b"#,
            #"\b(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)\s+\d{1,2}\b"#,
            #"\b\d{1,2}/\d{1,2}(?:/\d{2,4})?\b"#,
            #"\b\d{1,2}:\d{2}\s*(?:am|pm)?\b"#,
            #"\b(?:today|tomorrow|tonight|monday|tuesday|wednesday|thursday|friday|saturday|sunday|eod|eow)\b"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                let range = NSRange(lower.startIndex..<lower.endIndex, in: lower)
                if regex.firstMatch(in: lower, range: range) != nil {
                    return true
                }
            }
        }
        return false
    }
}
