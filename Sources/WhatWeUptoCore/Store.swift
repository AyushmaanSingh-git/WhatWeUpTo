import Foundation

public actor WorkspaceStore {
    nonisolated public let baseDirectory: URL
    nonisolated public let storeFileURL: URL
    nonisolated public let configFileURL: URL
    nonisolated public let officialInboxURL: URL
    nonisolated public let unofficialInboxURL: URL

    private var report: AnalysisReport
    private var llmConfig: LLMConfig
    private var processedInboxFiles: Set<String> = []
    private let analyzer = WhatWeUptoAnalyzer()
    private let desktopReader = WhatsAppDesktopReader()

    public init(baseDirectory: URL? = nil) {
        let root = baseDirectory ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".whatweupto", isDirectory: true)
        self.baseDirectory = root
        self.storeFileURL = root.appendingPathComponent("store.json")
        self.configFileURL = root.appendingPathComponent("config.json")
        self.officialInboxURL = root.appendingPathComponent("inbox/official", isDirectory: true)
        self.unofficialInboxURL = root.appendingPathComponent("inbox/unofficial", isDirectory: true)

        try? FileManager.default.createDirectory(at: officialInboxURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: unofficialInboxURL, withIntermediateDirectories: true)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        if let data = try? Data(contentsOf: storeFileURL),
           let loaded = try? decoder.decode(AnalysisReport.self, from: data) {
            self.report = loaded
        } else {
            self.report = AnalysisReport(trackingStartedAt: Date())
        }

        if let cfgData = try? Data(contentsOf: configFileURL),
           let loadedCfg = try? decoder.decode(LLMConfig.self, from: cfgData) {
            self.llmConfig = loadedCfg
        } else {
            let defaultProvider: LLMProvider = LLMExtractor.isAppleLocalAvailable ? .appleLocal : .localOnly
            self.llmConfig = LLMConfig(provider: defaultProvider)
        }
    }

    public func currentReport() -> AnalysisReport {
        report
    }

    public func currentConfig() -> LLMConfig {
        llmConfig
    }

    public func updateConfig(_ config: LLMConfig) {
        self.llmConfig = config
        saveConfig()
    }

    public func whatsappContainerStatus(folderURL: URL? = nil) -> WhatsAppContainerStatus {
        desktopReader.checkStatus(folderURL: folderURL)
    }

    /// Discovers WhatsApp Desktop groups and merges newly seen ones into `llmConfig.monitoredGroups`.
    /// Newly discovered groups default to unchecked (`isEnabled == false`) while preserving existing selections.
    @discardableResult
    public func refreshWhatsAppGroups(folderURL: URL? = nil) -> [MonitoredGroup] {
        let discovered = desktopReader.listGroupChats(folderURL: folderURL)
        guard !discovered.isEmpty else { return llmConfig.monitoredGroups }

        var existingByID = Dictionary(uniqueKeysWithValues: llmConfig.monitoredGroups.map { ($0.id, $0) })
        for grp in discovered {
            if var existing = existingByID[grp.id] {
                existing.name = grp.name
                if let latest = grp.lastSyncedAt {
                    existing.lastSyncedAt = max(existing.lastSyncedAt ?? .distantPast, latest)
                }
                existingByID[grp.id] = existing
            } else {
                existingByID[grp.id] = grp
            }
        }
        llmConfig.monitoredGroups = Array(existingByID.values).sorted {
            if $0.isEnabled != $1.isEnabled { return $0.isEnabled }
            return ($0.lastSyncedAt ?? .distantPast) > ($1.lastSyncedAt ?? .distantPast)
        }
        saveConfig()
        return llmConfig.monitoredGroups
    }

    @discardableResult
    public func setAllGroupsEnabled(_ enabled: Bool) -> [MonitoredGroup] {
        for idx in llmConfig.monitoredGroups.indices {
            llmConfig.monitoredGroups[idx].isEnabled = enabled
        }
        saveConfig()
        return llmConfig.monitoredGroups
    }

    /// Sets the baseline timestamp (`trackingStartedAt`) to a custom date (e.g., earlier for testing)
    /// without removing unseen checklist items unless `clearExistingItems` is true.
    @discardableResult
    public func setBaseline(to date: Date, clearExistingItems: Bool = false) -> AnalysisReport {
        if clearExistingItems {
            report = AnalysisReport(trackingStartedAt: date, lastAutoSyncAt: date)
        } else {
            report.trackingStartedAt = date
            report.lastAutoSyncAt = date
        }
        saveReport()
        return report
    }

    /// Sets the "start from now" baseline so older WhatsApp history before this moment is ignored.
    @discardableResult
    public func resetBaselineToNow(clearExistingItems: Bool = false) -> AnalysisReport {
        setBaseline(to: Date(), clearExistingItems: clearExistingItems)
    }

    /// Automatically pulls ONLY messages newer than `max(trackingStartedAt, lastAutoSyncAt)` from the user-authorized WhatsApp folder.
    /// Never removes unseen checklist items!
    @discardableResult
    public func syncFromWhatsAppDesktop(folderURL: URL? = nil) async -> Bool {
        guard desktopReader.checkStatus(folderURL: folderURL).isReady else {
            return false
        }

        if llmConfig.monitoredGroups.isEmpty {
            _ = refreshWhatsAppGroups(folderURL: folderURL)
        }
        let cutoff = report.trackingStartedAt
        let messages = desktopReader.fetchMessages(
            since: cutoff,
            monitoredGroups: llmConfig.monitoredGroups,
            folderURL: folderURL
        )

        report.lastAutoSyncAt = Date()
        let unseenMessages = messages.filter { !report.processedMessageIDs.contains($0.id) }
        guard !unseenMessages.isEmpty else {
            saveReport()
            return false
        }

        let fresh = await analyzer.analyze(messages: unseenMessages, config: llmConfig)
        mergeIntoReport(fresh)
        saveReport()
        return true
    }

    @discardableResult
    public func ingest(officialText: String, unofficialText: String, replaceExisting: Bool = false) async -> AnalysisReport {
        let fresh = await analyzer.analyze(
            officialText: officialText,
            unofficialText: unofficialText,
            config: llmConfig
        )

        if replaceExisting {
            var replaced = fresh
            replaced.trackingStartedAt = report.trackingStartedAt
            report = replaced
        } else {
            mergeIntoReport(fresh)
        }
        saveReport()
        return report
    }

    @discardableResult
    public func ingestPDF(url: URL, group: GroupKind) async -> Bool {
        let parser = WhatsAppParser()
        let name = url.lastPathComponent
        let now = Date()
        let rawTS = ISO8601DateFormatter().string(from: now)
        let inspection = PDFNoticeScanner().inspect(url: url, displayName: name)
        let text: String
        let extractedForURLs: String
        switch inspection {
        case .notice(let extracted):
            text = "[PDF Notice: \(name)]\n\(extracted)"
            extractedForURLs = extracted
        case .nonNotice(_, let summary):
            text = summary
            extractedForURLs = ""
        }
        let msg = ChatMessage(
            id: parser.stableHash("pdf|\(url.path)|\(rawTS)"),
            timestamp: now,
            rawTimestamp: rawTS,
            sender: "PDF Notice",
            text: text,
            group: group,
            groupName: group.displayName,
            isSystemMessage: false,
            urls: parser.extractURLs(from: extractedForURLs),
            attachments: [name]
        )
        let fresh = await analyzer.analyze(messages: [msg], config: llmConfig)
        mergeIntoReport(fresh)
        saveReport()
        return true
    }

    @discardableResult
    public func loadDemo() async -> AnalysisReport {
        await ingest(
            officialText: SampleData.officialChat,
            unofficialText: SampleData.unofficialChat,
            replaceExisting: true
        )
    }

    @discardableResult
    public func markFeedItemRead(id: String) -> AnalysisReport {
        report.readItemIDs.insert(id)
        if let idx = report.feedItems.firstIndex(where: { $0.id == id }) {
            report.feedItems[idx].isRead = true
            report.feedItems[idx].readAt = Date()
        }
        if let todoIdx = report.todos.firstIndex(where: { $0.id == id }) {
            report.todos[todoIdx].isCompleted = true
        }
        saveReport()
        return report
    }

    @discardableResult
    public func markFeedItemUnread(id: String) -> AnalysisReport {
        report.readItemIDs.remove(id)
        if let idx = report.feedItems.firstIndex(where: { $0.id == id }) {
            report.feedItems[idx].isRead = false
            report.feedItems[idx].readAt = nil
        }
        if let todoIdx = report.todos.firstIndex(where: { $0.id == id }) {
            report.todos[todoIdx].isCompleted = false
        }
        saveReport()
        return report
    }

    @discardableResult
    public func toggleTodo(id: String) -> AnalysisReport {
        if let idx = report.todos.firstIndex(where: { $0.id == id }) {
            report.todos[idx].isCompleted.toggle()
            let done = report.todos[idx].isCompleted
            if done {
                report.readItemIDs.insert(id)
            } else {
                report.readItemIDs.remove(id)
            }
            if let fIdx = report.feedItems.firstIndex(where: { $0.id == id }) {
                report.feedItems[fIdx].isRead = done
                report.feedItems[fIdx].readAt = done ? Date() : nil
            }
            saveReport()
        }
        return report
    }

    @discardableResult
    public func addManualTodo(title: String, subject: String, priority: Priority, group: GroupKind = .official) -> AnalysisReport {
        let id = "todo-manual-\(UUID().uuidString.prefix(8))"
        let cleanSubject = subject.isEmpty ? "General" : subject
        let item = TodoItem(
            id: id,
            title: title,
            details: "Added manually",
            subject: cleanSubject,
            priority: priority,
            isCompleted: false,
            sourceGroup: group,
            sender: "You"
        )
        let feed = FeedItem(
            id: id,
            kind: .todo,
            title: title,
            details: "Added manually",
            fullMessage: title,
            subject: cleanSubject,
            priority: priority,
            groupName: "Personal",
            groupKind: group,
            sender: "You",
            timestamp: Date()
        )
        report.todos.insert(item, at: 0)
        report.feedItems.insert(feed, at: 0)
        saveReport()
        return report
    }

    public func clearAll(preserveBaseline: Bool = false) -> AnalysisReport {
        let baseline = preserveBaseline ? report.trackingStartedAt : Date()
        report = AnalysisReport(trackingStartedAt: baseline, lastAutoSyncAt: nil)
        processedInboxFiles.removeAll()
        saveReport()
        return report
    }

    /// Automatically scans `~/.whatweupto/inbox/official` and `~/.whatweupto/inbox/unofficial`
    /// for newly dropped `.txt` exports and `.pdf` notice files.
    @discardableResult
    public func scanInboxIfNeeded() async -> Bool {
        var newOfficialTexts: [String] = []
        var newUnofficialTexts: [String] = []
        var pdfMessages: [ChatMessage] = []
        let pdfScanner = PDFNoticeScanner()
        let parser = WhatsAppParser()
        let isoFormatter = ISO8601DateFormatter()

        for (dir, isOfficial) in [(officialInboxURL, true), (unofficialInboxURL, false)] {
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for fileURL in files {
                let ext = fileURL.pathExtension.lowercased()
                guard ext == "txt" || ext == "pdf" else { continue }
                let modDate = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
                let token = "\(fileURL.path)|\(modDate.timeIntervalSince1970)"
                guard !processedInboxFiles.contains(token) else { continue }

                if ext == "txt", let content = try? String(contentsOf: fileURL, encoding: .utf8) {
                    processedInboxFiles.insert(token)
                    if isOfficial {
                        newOfficialTexts.append(content)
                    } else {
                        newUnofficialTexts.append(content)
                    }
                } else if ext == "pdf" {
                    processedInboxFiles.insert(token)
                    let groupKind: GroupKind = isOfficial ? .official : .unofficial
                    let name = fileURL.lastPathComponent
                    let rawTS = isoFormatter.string(from: modDate)
                    let text: String
                    let urlSource: String
                    switch pdfScanner.inspect(url: fileURL, displayName: name) {
                    case .notice(let extracted):
                        text = "[PDF Notice: \(name)]\n\(extracted)"
                        urlSource = extracted
                    case .nonNotice(_, let summary):
                        text = summary
                        urlSource = ""
                    }
                    pdfMessages.append(ChatMessage(
                        id: parser.stableHash("pdf|\(fileURL.path)|\(rawTS)"),
                        timestamp: modDate,
                        rawTimestamp: rawTS,
                        sender: "PDF Notice",
                        text: text,
                        group: groupKind,
                        groupName: groupKind.displayName,
                        isSystemMessage: false,
                        urls: parser.extractURLs(from: urlSource),
                        attachments: [name]
                    ))
                }
            }
        }

        if newOfficialTexts.isEmpty && newUnofficialTexts.isEmpty && pdfMessages.isEmpty {
            return false
        }

        if !newOfficialTexts.isEmpty || !newUnofficialTexts.isEmpty {
            await ingest(
                officialText: newOfficialTexts.joined(separator: "\n"),
                unofficialText: newUnofficialTexts.joined(separator: "\n"),
                replaceExisting: false
            )
        }
        if !pdfMessages.isEmpty {
            let freshPDF = await analyzer.analyze(messages: pdfMessages, config: llmConfig)
            mergeIntoReport(freshPDF)
            saveReport()
        }
        return true
    }

    private func mergeIntoReport(_ incoming: AnalysisReport) {
        let existingCompletion: [String: Bool] = Dictionary(
            uniqueKeysWithValues: report.todos.map { ($0.id, $0.isCompleted) }
        )

        let consolidator = EventConsolidator()
        var mergedFeed = report.feedItems
        for var item in incoming.feedItems {
            if report.readItemIDs.contains(item.id) {
                item.isRead = true
            }
            if let idx = mergedFeed.firstIndex(where: { consolidator.isSameEvent($0, item) }) {
                let (consolidated, resurfaced) = consolidator.merge(existing: mergedFeed[idx], incoming: item)
                mergedFeed[idx] = consolidated
                if resurfaced {
                    report.readItemIDs.remove(consolidated.id)
                }
            } else {
                mergedFeed.append(item)
            }
        }

        var mergedTodos = report.todos
        for var todo in incoming.todos {
            if let completed = existingCompletion[todo.id] {
                todo.isCompleted = completed
            } else if report.readItemIDs.contains(todo.id) {
                todo.isCompleted = true
            }
            if let idx = mergedTodos.firstIndex(where: { $0.id == todo.id }) {
                mergedTodos[idx] = todo
            } else {
                mergedTodos.append(todo)
            }
        }

        var mergedDeadlines = report.deadlines
        for dl in incoming.deadlines where !mergedDeadlines.contains(where: { $0.id == dl.id }) {
            mergedDeadlines.append(dl)
        }

        var mergedUpdates = report.updates
        for upd in incoming.updates where !mergedUpdates.contains(where: { $0.id == upd.id }) {
            mergedUpdates.append(upd)
        }

        var mergedMaterials = report.studyMaterials
        for mat in incoming.studyMaterials where !mergedMaterials.contains(where: { $0.urlOrAttachment.lowercased() == mat.urlOrAttachment.lowercased() }) {
            mergedMaterials.append(mat)
        }

        report.feedItems = EventConsolidator.sortFeedItems(mergedFeed)
        report.todos = mergedTodos.sorted { $0.priority > $1.priority }
        report.deadlines = mergedDeadlines.sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
        report.updates = mergedUpdates.sorted { $0.timestamp > $1.timestamp }
        report.studyMaterials = mergedMaterials.sorted { $0.timestamp > $1.timestamp }

        let newIDs = incoming.processedMessageIDs.subtracting(report.processedMessageIDs)
        if !newIDs.isEmpty {
            report.processedMessageIDs.formUnion(incoming.processedMessageIDs)
            report.stats.totalMessages += incoming.stats.totalMessages
            report.stats.officialMessages += incoming.stats.officialMessages
            report.stats.unofficialMessages += incoming.stats.unofficialMessages
            report.stats.signalMessages += incoming.stats.signalMessages
            report.stats.noiseDropped += incoming.stats.noiseDropped
            report.stats.unofficialNoiseDropped += incoming.stats.unofficialNoiseDropped
        } else if report.stats.totalMessages == 0 {
            report.stats = incoming.stats
            report.processedMessageIDs = incoming.processedMessageIDs
        }

        report.stats.providerUsed = incoming.stats.providerUsed
        report.stats.lastAnalyzedAt = Date()
        report.droppedNoiseSamples = Array((incoming.droppedNoiseSamples + report.droppedNoiseSamples).prefix(40))
        report.keptSignalSamples = Array((incoming.keptSignalSamples + report.keptSignalSamples).prefix(40))
    }

    private func saveReport() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(report) {
            try? data.write(to: storeFileURL, options: .atomic)
        }
    }

    private func saveConfig() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(llmConfig) {
            try? data.write(to: configFileURL, options: .atomic)
        }
    }
}
