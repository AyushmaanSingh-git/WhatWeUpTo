import Foundation

public enum GroupKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case official
    case unofficial

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .official: return "Official Group"
        case .unofficial: return "Unofficial Group"
        }
    }
}

public enum Priority: String, Codable, Sendable, CaseIterable, Comparable {
    case low
    case medium
    case high
    case critical

    private var sortOrder: Int {
        switch self {
        case .low: return 0
        case .medium: return 1
        case .high: return 2
        case .critical: return 3
        }
    }

    public static func < (lhs: Priority, rhs: Priority) -> Bool {
        lhs.sortOrder < rhs.sortOrder
    }
}

public enum LLMProvider: String, Codable, Sendable, CaseIterable, Identifiable {
    case appleLocal = "apple"
    case localOnly = "local"
    case gemini = "gemini"
    case openAI = "openai"
    case anthropic = "claude"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .appleLocal: return "Apple Local AI (On-Device Mac)"
        case .localOnly: return "Offline Rule Engine (Instant)"
        case .gemini: return "Google Gemini (API Key)"
        case .openAI: return "OpenAI (GPT / Codex)"
        case .anthropic: return "Anthropic (Claude)"
        }
    }

    public var defaultModel: String {
        switch self {
        case .appleLocal: return "apple-foundation-model"
        case .localOnly: return "rule-based-v1"
        case .gemini: return "gemini-2.5-flash"
        case .openAI: return "gpt-4.1-mini"
        case .anthropic: return "claude-sonnet-4-20250514"
        }
    }
}

public enum FeedItemKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case deadline
    case todo
    case update
    case material

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .deadline: return "Deadline"
        case .todo: return "To-Do"
        case .update: return "Update"
        case .material: return "Material"
        }
    }
}

public enum MessageTone: String, Codable, Sendable {
    case strict
    case normal
}

public struct DateChangeEntry: Codable, Sendable, Hashable, Identifiable {
    public var id: String { "\(previousDueText)->\(newDueText)-\(Int(changedAt.timeIntervalSince1970))" }
    public let previousDueText: String
    public let newDueText: String
    public let changedAt: Date
    public let reason: String

    public init(previousDueText: String, newDueText: String, changedAt: Date, reason: String) {
        self.previousDueText = previousDueText
        self.newDueText = newDueText
        self.changedAt = changedAt
        self.reason = reason
    }
}

public struct RelatedMessageEntry: Codable, Sendable, Hashable, Identifiable {
    public var id: String { "\(Int(timestamp.timeIntervalSince1970))-\(sender)-\(text.prefix(24))" }
    public let sender: String
    public let text: String
    public let timestamp: Date
    public let isReminder: Bool

    public init(sender: String, text: String, timestamp: Date, isReminder: Bool = true) {
        self.sender = sender
        self.text = text
        self.timestamp = timestamp
        self.isReminder = isReminder
    }
}

public struct FeedItem: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public var kind: FeedItemKind
    public var title: String
    public var details: String
    public var fullMessage: String?
    public var subject: String
    public var priority: Priority
    public var tone: MessageTone?
    public var dueText: String?
    public var dueDate: Date?
    public var dueBasis: String?
    public var dateHistory: [DateChangeEntry]?
    public var relatedMessages: [RelatedMessageEntry]?
    public var reminderCount: Int?
    public var urlOrAttachment: String?
    public var groupName: String
    public var groupKind: GroupKind
    public var sender: String
    public var timestamp: Date
    public var isRead: Bool
    public var readAt: Date?

    public var isImportantSection: Bool {
        if let tone {
            return tone == .strict
        }
        return priority == .critical || priority == .high
    }

    public init(
        id: String,
        kind: FeedItemKind,
        title: String,
        details: String = "",
        fullMessage: String? = nil,
        subject: String = "General",
        priority: Priority = .medium,
        tone: MessageTone? = nil,
        dueText: String? = nil,
        dueDate: Date? = nil,
        dueBasis: String? = nil,
        dateHistory: [DateChangeEntry]? = nil,
        relatedMessages: [RelatedMessageEntry]? = nil,
        reminderCount: Int? = nil,
        urlOrAttachment: String? = nil,
        groupName: String = "Class Group",
        groupKind: GroupKind = .official,
        sender: String = "Class",
        timestamp: Date = Date(),
        isRead: Bool = false,
        readAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.details = details
        self.fullMessage = fullMessage
        self.subject = subject
        self.priority = priority
        self.tone = tone
        self.dueText = dueText
        self.dueDate = dueDate
        self.dueBasis = dueBasis
        self.dateHistory = dateHistory
        self.relatedMessages = relatedMessages
        self.reminderCount = reminderCount
        self.urlOrAttachment = urlOrAttachment
        self.groupName = groupName
        self.groupKind = groupKind
        self.sender = sender
        self.timestamp = timestamp
        self.isRead = isRead
        self.readAt = readAt
    }
}

public struct MonitoredGroup: Codable, Sendable, Identifiable, Hashable {
    public let id: String // JID or stable group key
    public var name: String
    public var kind: GroupKind
    public var isEnabled: Bool
    public var lastSyncedAt: Date?

    public init(
        id: String,
        name: String,
        kind: GroupKind = .unofficial,
        isEnabled: Bool = false,
        lastSyncedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isEnabled = isEnabled
        self.lastSyncedAt = lastSyncedAt
    }
}

public struct ChatMessage: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let timestamp: Date
    public let rawTimestamp: String
    public let sender: String
    public let text: String
    public let group: GroupKind
    public let groupName: String
    public let isSystemMessage: Bool
    public let urls: [String]
    public let attachments: [String]

    public init(
        id: String,
        timestamp: Date,
        rawTimestamp: String,
        sender: String,
        text: String,
        group: GroupKind,
        groupName: String? = nil,
        isSystemMessage: Bool = false,
        urls: [String] = [],
        attachments: [String] = []
    ) {
        self.id = id
        self.timestamp = timestamp
        self.rawTimestamp = rawTimestamp
        self.sender = sender
        self.text = text
        self.group = group
        self.groupName = groupName ?? group.displayName
        self.isSystemMessage = isSystemMessage
        self.urls = urls
        self.attachments = attachments
    }
}

public enum NoiseDecision: String, Codable, Sendable {
    case signal
    case noise
}

public struct FilteredMessage: Codable, Sendable, Identifiable {
    public var id: String { message.id }
    public let message: ChatMessage
    public let decision: NoiseDecision
    public let score: Int
    public let reasons: [String]

    public init(message: ChatMessage, decision: NoiseDecision, score: Int, reasons: [String]) {
        self.message = message
        self.decision = decision
        self.score = score
        self.reasons = reasons
    }
}

public struct TodoItem: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public var title: String
    public var details: String
    public var subject: String
    public var priority: Priority
    public var dueDateISO: String?
    public var isCompleted: Bool
    public var sourceGroup: GroupKind
    public var sender: String
    public var createdAt: Date

    public init(
        id: String,
        title: String,
        details: String = "",
        subject: String = "General",
        priority: Priority = .medium,
        dueDateISO: String? = nil,
        isCompleted: Bool = false,
        sourceGroup: GroupKind,
        sender: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.details = details
        self.subject = subject
        self.priority = priority
        self.dueDateISO = dueDateISO
        self.isCompleted = isCompleted
        self.sourceGroup = sourceGroup
        self.sender = sender
        self.createdAt = createdAt
    }
}

public struct DeadlineItem: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public var title: String
    public var subject: String
    public var dueText: String
    public var dueDate: Date?
    public var category: String
    public var priority: Priority
    public var sourceGroup: GroupKind
    public var sourceExcerpt: String

    public init(
        id: String,
        title: String,
        subject: String = "General",
        dueText: String,
        dueDate: Date? = nil,
        category: String = "Assignment",
        priority: Priority = .high,
        sourceGroup: GroupKind,
        sourceExcerpt: String
    ) {
        self.id = id
        self.title = title
        self.subject = subject
        self.dueText = dueText
        self.dueDate = dueDate
        self.category = category
        self.priority = priority
        self.sourceGroup = sourceGroup
        self.sourceExcerpt = sourceExcerpt
    }
}

public struct ClassUpdate: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public var title: String
    public var summary: String
    public var category: String
    public var subject: String
    public var sourceGroup: GroupKind
    public var sender: String
    public var timestamp: Date
    public var isImportant: Bool

    public init(
        id: String,
        title: String,
        summary: String,
        category: String = "Notice",
        subject: String = "General",
        sourceGroup: GroupKind,
        sender: String,
        timestamp: Date,
        isImportant: Bool = true
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.category = category
        self.subject = subject
        self.sourceGroup = sourceGroup
        self.sender = sender
        self.timestamp = timestamp
        self.isImportant = isImportant
    }
}

public struct StudyMaterial: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public var title: String
    public var subject: String
    public var materialType: String
    public var urlOrAttachment: String
    public var contextNote: String
    public var sourceGroup: GroupKind
    public var sharedBy: String
    public var timestamp: Date

    public init(
        id: String,
        title: String,
        subject: String = "General",
        materialType: String,
        urlOrAttachment: String,
        contextNote: String,
        sourceGroup: GroupKind,
        sharedBy: String,
        timestamp: Date
    ) {
        self.id = id
        self.title = title
        self.subject = subject
        self.materialType = materialType
        self.urlOrAttachment = urlOrAttachment
        self.contextNote = contextNote
        self.sourceGroup = sourceGroup
        self.sharedBy = sharedBy
        self.timestamp = timestamp
    }
}

public struct AnalysisStats: Codable, Sendable {
    public var totalMessages: Int
    public var officialMessages: Int
    public var unofficialMessages: Int
    public var signalMessages: Int
    public var noiseDropped: Int
    public var unofficialNoiseDropped: Int
    public var providerUsed: String
    public var lastAnalyzedAt: Date

    public var noiseReductionPercent: Int {
        guard totalMessages > 0 else { return 0 }
        return Int((Double(noiseDropped) / Double(totalMessages) * 100.0).rounded())
    }

    public init(
        totalMessages: Int = 0,
        officialMessages: Int = 0,
        unofficialMessages: Int = 0,
        signalMessages: Int = 0,
        noiseDropped: Int = 0,
        unofficialNoiseDropped: Int = 0,
        providerUsed: String = LLMProvider.appleLocal.displayName,
        lastAnalyzedAt: Date = Date()
    ) {
        self.totalMessages = totalMessages
        self.officialMessages = officialMessages
        self.unofficialMessages = unofficialMessages
        self.signalMessages = signalMessages
        self.noiseDropped = noiseDropped
        self.unofficialNoiseDropped = unofficialNoiseDropped
        self.providerUsed = providerUsed
        self.lastAnalyzedAt = lastAnalyzedAt
    }
}

public struct AnalysisReport: Codable, Sendable {
    public var feedItems: [FeedItem]
    public var todos: [TodoItem]
    public var deadlines: [DeadlineItem]
    public var updates: [ClassUpdate]
    public var studyMaterials: [StudyMaterial]
    public var droppedNoiseSamples: [FilteredMessage]
    public var keptSignalSamples: [FilteredMessage]
    public var stats: AnalysisStats
    public var processedMessageIDs: Set<String>
    public var readItemIDs: Set<String>
    public var trackingStartedAt: Date
    public var lastAutoSyncAt: Date?

    public var unreadFeedItems: [FeedItem] {
        feedItems.filter { !$0.isRead }
    }

    public var readFeedItems: [FeedItem] {
        feedItems.filter { $0.isRead }
    }

    public init(
        feedItems: [FeedItem] = [],
        todos: [TodoItem] = [],
        deadlines: [DeadlineItem] = [],
        updates: [ClassUpdate] = [],
        studyMaterials: [StudyMaterial] = [],
        droppedNoiseSamples: [FilteredMessage] = [],
        keptSignalSamples: [FilteredMessage] = [],
        stats: AnalysisStats = AnalysisStats(),
        processedMessageIDs: Set<String> = [],
        readItemIDs: Set<String> = [],
        trackingStartedAt: Date = Date(),
        lastAutoSyncAt: Date? = nil
    ) {
        self.feedItems = feedItems
        self.todos = todos
        self.deadlines = deadlines
        self.updates = updates
        self.studyMaterials = studyMaterials
        self.droppedNoiseSamples = droppedNoiseSamples
        self.keptSignalSamples = keptSignalSamples
        self.stats = stats
        self.processedMessageIDs = processedMessageIDs
        self.readItemIDs = readItemIDs
        self.trackingStartedAt = trackingStartedAt
        self.lastAutoSyncAt = lastAutoSyncAt
    }
}

public struct LLMConfig: Codable, Sendable {
    public var provider: LLMProvider
    public var apiKey: String
    public var model: String
    public var customEndpoint: String
    public var autoSyncEnabled: Bool
    public var syncIntervalSeconds: Int
    public var monitoredGroups: [MonitoredGroup]

    public init(
        provider: LLMProvider = .appleLocal,
        apiKey: String = "",
        model: String = "",
        customEndpoint: String = "",
        autoSyncEnabled: Bool = true,
        syncIntervalSeconds: Int = 30,
        monitoredGroups: [MonitoredGroup] = []
    ) {
        self.provider = provider
        self.apiKey = apiKey
        self.model = model.isEmpty ? provider.defaultModel : model
        self.customEndpoint = customEndpoint
        self.autoSyncEnabled = autoSyncEnabled
        self.syncIntervalSeconds = syncIntervalSeconds
        self.monitoredGroups = monitoredGroups
    }
}
