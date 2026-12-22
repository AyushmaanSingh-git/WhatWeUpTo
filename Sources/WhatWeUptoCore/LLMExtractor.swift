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
        guard config.provider != .localOnly, !signals.isEmpty else {
            return baseline
        }

        if config.provider != .appleLocal && config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return baseline
        }

        let prompt = buildPrompt(signals: Array(signals.prefix(120)))

        do {
            let rawJSON: String
            switch config.provider {
            case .localOnly:
                return baseline
            case .appleLocal:
                rawJSON = try await callAppleLocal(prompt: prompt)
            case .openAI:
                rawJSON = try await callOpenAI(prompt: prompt, config: config)
            case .anthropic:
                rawJSON = try await callAnthropic(prompt: prompt, config: config)
            case .gemini:
                rawJSON = try await callGemini(prompt: prompt, config: config)
            }

            if let parsed = decodeLLMJSON(rawJSON) {
                return merge(llmPayload: parsed, into: baseline, provider: config.provider)
            }
        } catch {
            // Gracefully fall back to local baseline while recording fallback reason
            var updated = baseline
            updated.stats.providerUsed = "\(config.provider.displayName) (Fallback -> Offline Rules)"
            return updated
        }

        return baseline
    }

    private func callAppleLocal(prompt: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, iOS 26.0, *) {
            guard SystemLanguageModel.default.availability == .available else {
                throw NSError(domain: "WhatWeUptoLLM", code: 1, userInfo: [NSLocalizedDescriptionKey: "Apple Intelligence not available on this device"])
            }
            let session = LanguageModelSession(
                instructions: "You are WhatWeUpTo!, an academic WhatsApp group analyzer. Output strict JSON matching the requested schema without markdown fences."
            )
            let response = try await session.respond(to: prompt)
            return response.content
        }
        #endif
        throw NSError(domain: "WhatWeUptoLLM", code: 2, userInfo: [NSLocalizedDescriptionKey: "Apple FoundationModels requires macOS 26+"])
    }

    private func buildPrompt(signals: [FilteredMessage]) -> String {
        let lines = signals.map { item -> String in
            let msg = item.message
            return "[\(msg.group.rawValue.uppercased()) | \(msg.rawTimestamp) | \(msg.sender)]: \(msg.text)"
        }.joined(separator: "\n")

        return """
        You are WhatWeUpto, an academic WhatsApp group analyzer.
        Below are pre-filtered messages from two student WhatsApp groups:
        - OFFICIAL: faculty/CR announcements
        - UNOFFICIAL: student group where banter was already stripped, leaving potential deadlines, leaked exam tips, class cancellations, or study links.

        Extract ONLY genuinely important, actionable items and return STRICT valid JSON (no markdown fences) matching this exact schema:
        {
          "todos": [{"title": "string", "details": "string", "subject": "string", "priority": "low|medium|high|critical", "dueDateISO": "YYYY-MM-DD or null", "sourceGroup": "official|unofficial", "sender": "string"}],
          "deadlines": [{"title": "string", "subject": "string", "dueText": "string", "category": "Exam|Assignment|Quiz|Viva|Lab|Admin", "priority": "low|medium|high|critical", "sourceGroup": "official|unofficial", "sourceExcerpt": "string"}],
          "updates": [{"title": "string", "summary": "string", "category": "Schedule|Venue|Notice|Exam Info|Class Tip", "subject": "string", "sourceGroup": "official|unofficial", "sender": "string", "isImportant": true}],
          "studyMaterials": [{"title": "string", "subject": "string", "materialType": "PDF|Slides|Drive|Video|Notes|PYQ|Code|Link", "urlOrAttachment": "string", "contextNote": "string", "sourceGroup": "official|unofficial", "sharedBy": "string"}]
        }

        Rules:
        - Ignore any remaining jokes, greetings, or chatter.
        - Deduplicate across OFFICIAL and UNOFFICIAL (prefer OFFICIAL when both mention the same event).
        - Keep titles crisp and student-friendly.

        MESSAGES:
        \(lines)
        """
    }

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

    private struct LLMPayload: Decodable {
        struct TodoDTO: Decodable {
            let title: String
            let details: String?
            let subject: String?
            let priority: String?
            let dueDateISO: String?
            let sourceGroup: String?
            let sender: String?
        }
        struct DeadlineDTO: Decodable {
            let title: String
            let subject: String?
            let dueText: String
            let category: String?
            let priority: String?
            let sourceGroup: String?
            let sourceExcerpt: String?
        }
        struct UpdateDTO: Decodable {
            let title: String
            let summary: String
            let category: String?
            let subject: String?
            let sourceGroup: String?
            let sender: String?
            let isImportant: Bool?
        }
        struct MaterialDTO: Decodable {
            let title: String
            let subject: String?
            let materialType: String?
            let urlOrAttachment: String
            let contextNote: String?
            let sourceGroup: String?
            let sharedBy: String?
        }

        let todos: [TodoDTO]?
        let deadlines: [DeadlineDTO]?
        let updates: [UpdateDTO]?
        let studyMaterials: [MaterialDTO]?
    }

    private func decodeLLMJSON(_ raw: String) -> LLMPayload? {
        let stripped = raw
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let start = stripped.firstIndex(of: "{"),
              let end = stripped.lastIndex(of: "}") else {
            return nil
        }
        let jsonString = String(stripped[start...end])
        guard let data = jsonString.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(LLMPayload.self, from: data)
    }

    private func merge(llmPayload: LLMPayload, into baseline: AnalysisReport, provider: LLMProvider) -> AnalysisReport {
        var result = baseline
        let parser = WhatsAppParser()
        let isoParser = ISO8601DateFormatter()

        if let dtoTodos = llmPayload.todos, !dtoTodos.isEmpty {
            result.todos = dtoTodos.map { dto in
                let group = GroupKind(rawValue: dto.sourceGroup?.lowercased() ?? "official") ?? .official
                let priority = Priority(rawValue: dto.priority?.lowercased() ?? "medium") ?? .medium
                return TodoItem(
                    id: "todo-\(parser.stableHash("\(dto.subject ?? "")|\(dto.title)"))",
                    title: dto.title,
                    details: dto.details ?? "",
                    subject: dto.subject ?? "General",
                    priority: priority,
                    dueDateISO: dto.dueDateISO,
                    isCompleted: false,
                    sourceGroup: group,
                    sender: dto.sender ?? "Class Group",
                    createdAt: Date()
                )
            }
        }

        if let dtoDeadlines = llmPayload.deadlines, !dtoDeadlines.isEmpty {
            result.deadlines = dtoDeadlines.map { dto in
                let group = GroupKind(rawValue: dto.sourceGroup?.lowercased() ?? "official") ?? .official
                let priority = Priority(rawValue: dto.priority?.lowercased() ?? "high") ?? .high
                return DeadlineItem(
                    id: "dl-\(parser.stableHash("\(dto.subject ?? "")|\(dto.title)|\(dto.dueText)"))",
                    title: dto.title,
                    subject: dto.subject ?? "General",
                    dueText: dto.dueText,
                    dueDate: isoParser.date(from: dto.dueText),
                    category: dto.category ?? "Assignment",
                    priority: priority,
                    sourceGroup: group,
                    sourceExcerpt: dto.sourceExcerpt ?? dto.title
                )
            }
        }

        if let dtoUpdates = llmPayload.updates, !dtoUpdates.isEmpty {
            result.updates = dtoUpdates.map { dto in
                let group = GroupKind(rawValue: dto.sourceGroup?.lowercased() ?? "official") ?? .official
                return ClassUpdate(
                    id: "upd-\(parser.stableHash("\(dto.title)|\(dto.summary)"))",
                    title: dto.title,
                    summary: dto.summary,
                    category: dto.category ?? "Notice",
                    subject: dto.subject ?? "General",
                    sourceGroup: group,
                    sender: dto.sender ?? "Class Group",
                    timestamp: Date(),
                    isImportant: dto.isImportant ?? true
                )
            }
        }

        if let dtoMaterials = llmPayload.studyMaterials, !dtoMaterials.isEmpty {
            result.studyMaterials = dtoMaterials.map { dto in
                let group = GroupKind(rawValue: dto.sourceGroup?.lowercased() ?? "unofficial") ?? .unofficial
                return StudyMaterial(
                    id: "mat-\(parser.stableHash(dto.urlOrAttachment))",
                    title: dto.title,
                    subject: dto.subject ?? "General",
                    materialType: dto.materialType ?? "Link",
                    urlOrAttachment: dto.urlOrAttachment,
                    contextNote: dto.contextNote ?? "",
                    sourceGroup: group,
                    sharedBy: dto.sharedBy ?? "Classmate",
                    timestamp: Date()
                )
            }
        }

        var rebuiltFeed: [FeedItem] = []
        for dl in result.deadlines {
            rebuiltFeed.append(FeedItem(
                id: dl.id,
                kind: .deadline,
                title: dl.title,
                details: dl.sourceExcerpt,
                subject: dl.subject,
                priority: dl.priority,
                dueText: dl.dueText,
                dueDate: dl.dueDate,
                groupName: dl.sourceGroup.displayName,
                groupKind: dl.sourceGroup,
                sender: "Class Group",
                timestamp: Date()
            ))
        }
        for todo in result.todos {
            rebuiltFeed.append(FeedItem(
                id: todo.id,
                kind: .todo,
                title: todo.title,
                details: todo.details,
                subject: todo.subject,
                priority: todo.priority,
                groupName: todo.sourceGroup.displayName,
                groupKind: todo.sourceGroup,
                sender: todo.sender,
                timestamp: todo.createdAt
            ))
        }
        for upd in result.updates {
            rebuiltFeed.append(FeedItem(
                id: upd.id,
                kind: .update,
                title: upd.title,
                details: upd.summary,
                subject: upd.subject,
                priority: upd.isImportant ? .high : .medium,
                groupName: upd.sourceGroup.displayName,
                groupKind: upd.sourceGroup,
                sender: upd.sender,
                timestamp: upd.timestamp
            ))
        }
        for mat in result.studyMaterials {
            rebuiltFeed.append(FeedItem(
                id: mat.id,
                kind: .material,
                title: mat.title,
                details: mat.contextNote,
                subject: mat.subject,
                priority: .medium,
                urlOrAttachment: mat.urlOrAttachment,
                groupName: mat.sourceGroup.displayName,
                groupKind: mat.sourceGroup,
                sender: mat.sharedBy,
                timestamp: mat.timestamp
            ))
        }
        if !rebuiltFeed.isEmpty {
            result.feedItems = rebuiltFeed
        }

        result.stats.providerUsed = provider.displayName
        result.stats.lastAnalyzedAt = Date()
        return result
    }
}
