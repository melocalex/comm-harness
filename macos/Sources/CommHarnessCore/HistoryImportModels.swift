import Foundation

// MARK: - M1: Day-One Local History, Scoped Identity & Style Personalization

public enum HistorySourceKind: String, Codable, Sendable, CaseIterable {
    case slackExport = "slack_export"
    case whatsappTxt = "whatsapp_txt"
    case telegramJson = "telegram_json"
    case gmailMbox = "gmail_mbox"
    case slackApi = "slack_api"
    case gmailApi = "gmail_api"
}

public enum AccountIsolationScope: String, Codable, Sendable {
    case work
    case personal
}

public enum ConversationVisibility: String, Codable, Sendable {
    case privateDM = "private_dm"
    case internalGroup = "internal_group"
    case externalGroup = "external_group"
    case emailDirect = "email_direct"
    case emailGroup = "email_group"
    case unknown
}

public enum MessageDirection: String, Codable, Sendable {
    case outgoing
    case incoming
    case system
}

public struct ConfirmedSelfIdentity: Codable, Sendable, Equatable {
    public var source: HistorySourceKind
    public var accountId: String
    public var scope: AccountIsolationScope
    public var selfUserIds: [String]       // e.g. Slack U-ID (never B-bot ID), Telegram from_id
    public var selfLabels: [String]        // e.g. WhatsApp self display label/phone
    public var selfEmails: [String]        // e.g. Gmail confirmed send-as aliases
    public var internalDomains: [String]   // user-configured org domains (never guessed)

    public init(
        source: HistorySourceKind,
        accountId: String,
        scope: AccountIsolationScope,
        selfUserIds: [String] = [],
        selfLabels: [String] = [],
        selfEmails: [String] = [],
        internalDomains: [String] = []
    ) {
        self.source = source
        self.accountId = accountId
        self.scope = scope
        self.selfUserIds = selfUserIds
        self.selfLabels = selfLabels
        self.selfEmails = selfEmails.map { $0.lowercased() }
        self.internalDomains = internalDomains.map { $0.lowercased() }
    }
}

public struct NormalizedHistoryMessage: Codable, Sendable, Equatable, Identifiable {
    public var id: String                  // stable scoped dedupe key
    public var source: HistorySourceKind
    public var accountId: String
    public var scope: AccountIsolationScope
    public var conversationId: String
    public var conversationTitle: String
    public var visibility: ConversationVisibility
    public var threadId: String?
    public var providerMessageId: String?
    public var timestamp: Date
    public var authorId: String
    public var authorDisplayName: String
    public var direction: MessageDirection
    public var language: String            // "pt" | "en" | "es" | "mixed"
    public var text: String
    public var replyToMessageId: String?
    public var isForwarded: Bool
    public var isEdited: Bool
    public var isDeleted: Bool
    public var isEligibleStyleSample: Bool
    public var pinned: Bool
    public var rejected: Bool
    public var provenance: String

    public init(
        id: String,
        source: HistorySourceKind,
        accountId: String,
        scope: AccountIsolationScope,
        conversationId: String,
        conversationTitle: String,
        visibility: ConversationVisibility,
        threadId: String? = nil,
        providerMessageId: String? = nil,
        timestamp: Date,
        authorId: String,
        authorDisplayName: String,
        direction: MessageDirection,
        language: String = "en",
        text: String,
        replyToMessageId: String? = nil,
        isForwarded: Bool = false,
        isEdited: Bool = false,
        isDeleted: Bool = false,
        isEligibleStyleSample: Bool = false,
        pinned: Bool = false,
        rejected: Bool = false,
        provenance: String = ""
    ) {
        self.id = id
        self.source = source
        self.accountId = accountId
        self.scope = scope
        self.conversationId = conversationId
        self.conversationTitle = conversationTitle
        self.visibility = visibility
        self.threadId = threadId
        self.providerMessageId = providerMessageId
        self.timestamp = timestamp
        self.authorId = authorId
        self.authorDisplayName = authorDisplayName
        self.direction = direction
        self.language = language
        self.text = text
        self.replyToMessageId = replyToMessageId
        self.isForwarded = isForwarded
        self.isEdited = isEdited
        self.isDeleted = isDeleted
        self.isEligibleStyleSample = isEligibleStyleSample
        self.pinned = pinned
        self.rejected = rejected
        self.provenance = provenance
    }
}

public struct HistoryImportPreview: Codable, Sendable, Equatable {
    public var source: HistorySourceKind
    public var accountId: String
    public var totalRowsRead: Int
    public var parsedMessages: Int
    public var outgoingCount: Int
    public var incomingCount: Int
    public var ignoredRows: Int
    public var duplicateRows: Int
    public var ambiguousAuthors: [String]
    public var ambiguousDateFormats: Bool
    public var warnings: [String]
    public var earliestDate: Date?
    public var latestDate: Date?
    public var messages: [NormalizedHistoryMessage]
}

public struct HistoryCommitResult: Codable, Sendable, Equatable {
    public var source: HistorySourceKind
    public var accountId: String
    public var inserted: Int
    public var updated: Int
    public var withdrawnRemoved: Int
    public var duplicatesSkipped: Int
    public var cancelled: Bool
    public var committedAt: Date
}

public struct RetrievedStylePair: Codable, Sendable, Equatable {
    public var incomingAsk: String?
    public var myResponse: String
    public var timestamp: Date
    public var visibility: ConversationVisibility
    public var language: String
    public var score: Double
    public var messageId: String
}

public struct StyleProfilePreview: Codable, Sendable, Equatable {
    public var conversationId: String
    public var conversationTitle: String
    public var visibility: ConversationVisibility
    public var sampleCount: Int
    public var earliestDate: Date?
    public var latestDate: Date?
    public var confidence: String          // "low" | "medium" | "high"
    public var avgCharLength: Int
    public var dominantLanguage: String
    public var traits: [String]
    public var supportingSnippets: [String]
    public var examplePreview: String
}

/// Scoped, evidence-based personalization snapshot derived strictly from verified local history
/// for the matching account, scope (work vs personal), conversation, and visibility.
/// Familiarity NEVER weakens C2/C3 safety boundaries.
public struct PersonalizationContext: Codable, Sendable, Equatable {
    public var accountId: String
    public var scope: AccountIsolationScope
    public var conversationId: String
    public var visibility: ConversationVisibility
    public var profile: StyleProfilePreview
    public var stylePairs: [RetrievedStylePair]
    public var prefersLowercaseOpenings: Bool
    public var prefersBriefReplies: Bool

    public init(
        accountId: String,
        scope: AccountIsolationScope,
        conversationId: String,
        visibility: ConversationVisibility,
        profile: StyleProfilePreview,
        stylePairs: [RetrievedStylePair],
        prefersLowercaseOpenings: Bool,
        prefersBriefReplies: Bool
    ) {
        self.accountId = accountId
        self.scope = scope
        self.conversationId = conversationId
        self.visibility = visibility
        self.profile = profile
        self.stylePairs = stylePairs
        self.prefersLowercaseOpenings = prefersLowercaseOpenings
        self.prefersBriefReplies = prefersBriefReplies
    }
}
