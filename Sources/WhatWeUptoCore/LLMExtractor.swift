import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

public struct LLMExtractor: Sendable {
    public init() {}

    public static var isAppleLocalAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            return SystemLanguageModel.default.availability == .available
        }
        #endif
        return false
    }

    public func enhanceReport(
        signals: [FilteredMessage],
        baseline: AnalysisReport,
        config: LLMConfig
    ) async -> AnalysisReport {
        guard config.provider != .localOnly, !baseline.feedItems.isEmpty else {
            return baseline
        }

        if config.provider != .appleLocal && config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return baseline
        }

        switch config.provider {
        case .localOnly:
            return baseline
        case .appleLocal:
            return await enhanceWithAppleLocal(baseline: baseline)
        case .openAI, .anthropic, .gemini:
            return await enhanceWithCloudLLM(baseline: baseline, config: config)
        }
    }

    // MARK: - Apple On-Device FoundationModels (Per-Item, Never Overflows Context Window)

    private func enhanceWithAppleLocal(baseline: AnalysisReport) async -> AnalysisReport {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            guard SystemLanguageModel.default.availability == .available else {
                var fallback = baseline
                fallback.stats.providerUsed = "Apple Local AI Unavailable (Offline Rules)"
                return fallback
            }

            var updated = baseline
            var successCount = 0
            let total = updated.feedItems.count

            let sentFormatter = DateFormatter()
            sentFormatter.locale = Locale(identifier: "en_GB")
            sentFormatter.dateFormat = "d MMM yyyy, HH:mm"

            for idx in updated.feedItems.indices {
                let item = updated.feedItems[idx]
                let raw = (item.fullMessage ?? item.details).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !raw.isEmpty else { continue }

                let bodySnippet = cleanForPrompt(raw, maxLength: 1800)
                let sentStr = sentFormatter.string(from: item.timestamp)
                let dueLine = item.dueText.map { "Resolved deadline (relative to sent date): \($0)" } ?? "No explicit deadline detected."

                let prompt = """
                Message sent on: \(sentStr)
                \(dueLine)
                Type: \(item.kind.label)
                Message:
                \(bodySnippet)
                """

                do {
                    let session = LanguageModelSession(
                        instructions: """
                        You summarize student WhatsApp notices into clean checklist entries.
                        Rules:
                        - title: concise 4 to 9 word summary of the main point or action. Never start with "Dear students", "Reminder", asterisks, or "[PDF Notice]". Do not copy the first sentence verbatim.
                        - summary: one concise sentence with key details (time, portal, file naming, or action).
                        - subject: 1 to 2 word course code or short tag (e.g., TCS 101, PCS 154, PME-153, DBMS, Exam, General).
                        - tone: "strict" if urgent, mandatory, firm, warning, exam, cancellation, or states consequences; otherwise "normal".
                        """
                    )
                    let result = try await session.respond(to: prompt, generating: SummarizedCard.self)
                    let cleanTitle = sanitizeTitle(result.content.title, fallback: item.title)
                    let cleanSummary = result.content.summary.trimmingCharacters(in: .whitespacesAndNewlines)
                    let cleanSubject = shortSubject(result.content.subject)
                    let cleanTone: MessageTone = result.content.tone.lowercased().contains("strict") ? .strict : .normal

                    updated.feedItems[idx].title = cleanTitle
                    if !cleanSummary.isEmpty {
                        updated.feedItems[idx].details = cleanSummary
                    }
                    if cleanSubject != "General" || updated.feedItems[idx].subject == "General" {
                        updated.feedItems[idx].subject = cleanSubject
                    }
                    applyTone(cleanTone, to: &updated.feedItems[idx])
                    successCount += 1
                } catch {
                    // Keep the clean deterministic baseline for this item and continue with remaining items.
                    continue
                }
            }

            updated.feedItems = EventConsolidator().consolidate(updated.feedItems)
            if successCount == 0 {
                updated.stats.providerUsed = "Apple Local AI (Fallback -> Offline Rules)"
            } else if successCount == total {
                updated.stats.providerUsed = "Apple Local AI"
            } else {
                updated.stats.providerUsed = "Apple Local AI (\(successCount)/\(total))"
            }
            updated.stats.lastAnalyzedAt = Date()
            return updated
        }
        #endif
        var fallback = baseline
        fallback.stats.providerUsed = "Offline Rules (macOS 26+ needed)"
        return fallback
    }

    // MARK: - Cloud LLM Enhancement (Batched Per 12 Items, Preserves Sent-Date Math & Metadata)

    private func enhanceWithCloudLLM(baseline: AnalysisReport, config: LLMConfig) async -> AnalysisReport {
        var updated = baseline
        let batchSize = 12
        var successCount = 0

        let sentFormatter = DateFormatter()
        sentFormatter.locale = Locale(identifier: "en_GB")
        sentFormatter.dateFormat = "d MMM yyyy, HH:mm"

        var start = 0
        while start < updated.feedItems.count {
            let end = min(start + batchSize, updated.feedItems.count)
            let slice = Array(updated.feedItems[start..<end])
            let prompt = buildCloudBatchPrompt(items: slice, sentFormatter: sentFormatter)

            do {
                let rawJSON: String
                switch config.provider {
                case .openAI:
                    rawJSON = try await callOpenAI(prompt: prompt, config: config)
                case .anthropic:
                    rawJSON = try await callAnthropic(prompt: prompt, config: config)
                case .gemini:
                    rawJSON = try await callGemini(prompt: prompt, config: config)
                case .appleLocal, .localOnly:
                    return updated
                }

                if let decoded = decodeBatchJSON(rawJSON) {
                    let byID = Dictionary(uniqueKeysWithValues: decoded.items.map { ($0.id, $0) })
                    for idx in start..<end {
                        let item = updated.feedItems[idx]
                        guard let patch = byID[item.id] else { continue }
                        updated.feedItems[idx].title = sanitizeTitle(patch.title, fallback: item.title)
                        if let sum = patch.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !sum.isEmpty {
                            updated.feedItems[idx].details = sum
                        }
                        if let sub = patch.subject {
                            let short = shortSubject(sub)
                            if short != "General" || item.subject == "General" {
                                updated.feedItems[idx].subject = short
                            }
                        }
                        if let rawTone = patch.tone?.lowercased() {
                            applyTone(rawTone.contains("strict") ? .strict : .normal, to: &updated.feedItems[idx])
                        }
                        successCount += 1
                    }
                }
            } catch {
                // Keep baseline for failed batch and continue
            }

            start = end
        }

        updated.feedItems = EventConsolidator().consolidate(updated.feedItems)
        if successCount == 0 {
            updated.stats.providerUsed = "\(config.provider.displayName) (Fallback -> Offline Rules)"
        } else if successCount == updated.feedItems.count {
            updated.stats.providerUsed = config.provider.displayName
        } else {
            updated.stats.providerUsed = "\(config.provider.displayName) (\(successCount)/\(updated.feedItems.count))"
        }
        updated.stats.lastAnalyzedAt = Date()
        return updated
    }

    private func buildCloudBatchPrompt(items: [FeedItem], sentFormatter: DateFormatter) -> String {
        let entries = items.map { item -> String in
            let sentStr = sentFormatter.string(from: item.timestamp)
            let dueLine = item.dueText.map { "Resolved deadline (relative to sent date): \($0)" } ?? "No deadline"
            let snippet = cleanForPrompt(item.fullMessage ?? item.details, maxLength: 1000)
            return """
            - id: "\(item.id)"
              sent: "\(sentStr)"
              due: "\(dueLine)"
              text: "\(snippet.replacingOccurrences(of: "\"", with: "'"))"
            """
        }.joined(separator: "\n")

        return """
        Summarize each student WhatsApp notice below into a concise checklist heading.
        Return STRICT valid JSON (no markdown fences) matching:
        {"items": [{"id": "exact-id", "title": "4-9 word summarized heading", "summary": "one short key-details sentence", "subject": "1-2 word course code or tag", "tone": "strict|normal"}]}

        Rules:
        - NEVER copy greetings ("Dear students"), "Reminder", asterisks, or "[PDF Notice: ...]" into title.
        - Summarize the actual action/point instead of slicing the start of the message.
        - Treat words like "today" and "tomorrow" strictly relative to the item's `sent` date.
        - Keep `subject` 1-2 words max (e.g., "TCS 101", "PCS 154", "DBMS", "Exam", "General").
        - Set `tone` to "strict" if wording is urgent, mandatory, firm, exam-related, cancellation, or warns of consequences; otherwise "normal".

        NOTICES:
        \(entries)
        """
    }

    // MARK: - HTTP Clients

    private func callOpenAI(prompt: String, config: LLMConfig) async throws -> String {
        let endpoint = config.customEndpoint.isEmpty
            ? "https://api.openai.com/v1/chat/completions"
            : config.customEndpoint
        guard let url = URL(string: endpoint) else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")

        let body: [String: Any] = [
            "model": config.model.isEmpty ? LLMProvider.openAI.defaultModel : config.model,
            "temperature": 0.1,
            "response_format": ["type": "json_object"],
            "messages": [
                ["role": "system", "content": "You output strict JSON only."],
                ["role": "user", "content": prompt]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        try validateHTTP(response: response, data: data)

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let choices = json?["choices"] as? [[String: Any]]
        let message = choices?.first?["message"] as? [String: Any]
        return message?["content"] as? String ?? ""
    }

    private func callAnthropic(prompt: String, config: LLMConfig) async throws -> String {
        let endpoint = config.customEndpoint.isEmpty
            ? "https://api.anthropic.com/v1/messages"
            : config.customEndpoint
        guard let url = URL(string: endpoint) else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        let body: [String: Any] = [
            "model": config.model.isEmpty ? LLMProvider.anthropic.defaultModel : config.model,
            "max_tokens": 2500,
            "temperature": 0.1,
            "messages": [
                ["role": "user", "content": prompt]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        try validateHTTP(response: response, data: data)

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let content = json?["content"] as? [[String: Any]]
        return content?.first?["text"] as? String ?? ""
    }

    private func callGemini(prompt: String, config: LLMConfig) async throws -> String {
        let model = config.model.isEmpty ? LLMProvider.gemini.defaultModel : config.model
        let endpoint = config.customEndpoint.isEmpty
            ? "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(config.apiKey)"
            : config.customEndpoint
        guard let url = URL(string: endpoint) else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "contents": [
                ["parts": [["text": prompt]]]
            ],
            "generationConfig": [
                "temperature": 0.1,
                "responseMimeType": "application/json"
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        try validateHTTP(response: response, data: data)

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let candidates = json?["candidates"] as? [[String: Any]]
        let content = candidates?.first?["content"] as? [String: Any]
        let parts = content?["parts"] as? [[String: Any]]
        return parts?.first?["text"] as? String ?? ""
    }

    private func validateHTTP(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw NSError(domain: "WhatWeUptoLLM", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    // MARK: - Helpers

    private struct BatchPayload: Decodable {
        struct PatchItem: Decodable {
            let id: String
            let title: String
            let summary: String?
            let subject: String?
            let tone: String?
        }
        let items: [PatchItem]
    }

    private func applyTone(_ tone: MessageTone, to item: inout FeedItem) {
        item.tone = tone
        if tone == .strict {
            item.priority = max(item.priority, .high)
        } else if item.priority == .high {
            item.priority = .medium
        }
    }

    private func decodeBatchJSON(_ raw: String) -> BatchPayload? {
        let stripped = raw
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let start = stripped.firstIndex(of: "{"),
              let end = stripped.lastIndex(of: "}") else {
            return nil
        }
        guard let data = String(stripped[start...end]).data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(BatchPayload.self, from: data)
    }

    private func cleanForPrompt(_ text: String, maxLength: Int) -> String {
        var s = text
            .replacingOccurrences(of: #"\[PDF Notice:[^\]]*\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\[PDF Attachment:[^\]]*\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count > maxLength {
            let idx = s.index(s.startIndex, offsetBy: maxLength)
            s = String(s[..<idx])
        }
        return s
    }

    private func sanitizeTitle(_ raw: String, fallback: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: #"[*_~"`]+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\[PDF Notice:[^\]]*\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".:-")))
        guard cleaned.count >= 4 else { return fallback }
        return cleaned
    }

    private func shortSubject(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "General" }
        let words = trimmed.split(separator: " ")
        if words.count <= 3 && trimmed.count <= 24 {
            return trimmed
        }
        return "General"
    }
}

#if canImport(FoundationModels)
@available(macOS 26.0, iOS 26.0, *)
@Generable
private struct SummarizedCard {
    @Guide(description: "Concise 4 to 9 word action-oriented heading summarizing the main point.")
    var title: String

    @Guide(description: "One short sentence summarizing key details or instructions.")
    var summary: String

    @Guide(description: "1 to 2 word course code or short tag like TCS 101, DBMS, Exam, or General.")
    var subject: String

    @Guide(description: "Set strictly to 'strict' if the tone is urgent, mandatory, firm, exam-related, or warns of consequences; otherwise 'normal'.")
    var tone: String
}
#endif
