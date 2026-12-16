import Foundation

// MARK: - Audience & Domain

public enum Sphere: String, Codable, Sendable, CaseIterable {
    case work
    case community
    case personal
}

public enum LifeArea: String, Codable, Sendable, CaseIterable {
    case work
    case personal
    case love
}

public enum OpenLoopStatus: String, Codable, Sendable, CaseIterable {
    case open
    case waiting
    case solved
}

/// Tracks what's still left to do, what's waiting, and what's already solved across work, personal, and love life.
public struct OpenLoopItem: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var area: LifeArea
    public var personOrRoom: String
    public var entityKey: String?
    public var title: String
    public var details: String
    public var status: OpenLoopStatus
    public var resolutionNote: String?
    public var dueAt: Date?
    public var tags: [String]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString.lowercased(),
        area: LifeArea = .work,
        personOrRoom: String,
        entityKey: String? = nil,
        title: String,
        details: String = "",
        status: OpenLoopStatus = .open,
        resolutionNote: String? = nil,
        dueAt: Date? = nil,
        tags: [String] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.area = area
        self.personOrRoom = personOrRoom
        self.entityKey = entityKey
        self.title = title
        self.details = details
        self.status = status
        self.resolutionNote = resolutionNote
        self.dueAt = dueAt
        self.tags = tags
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public enum Domain: String, Codable, Sendable, CaseIterable {
    case workInternal = "work_internal"
    case workClient = "work_client"
    case recruitingExec = "recruiting_exec"
    case techCommunity = "tech_community"
    case closeFriend = "close_friend"
    case family = "family"
    case partner = "partner"
    case unknown = "unknown"

    public var sphere: Sphere {
        switch self {
        case .workInternal, .workClient, .recruitingExec, .unknown:
            return .work
        case .techCommunity:
            return .community
        case .closeFriend, .family, .partner:
            return .personal
        }
    }

    public var lifeArea: LifeArea {
        switch self {
        case .workInternal, .workClient, .recruitingExec, .unknown:
            return .work
        case .partner:
            return .love
        case .techCommunity, .closeFriend, .family:
            return .personal
        }
    }

    public var defaultPowerDynamic: PowerDynamic {
        switch self {
        case .workClient, .recruitingExec, .unknown:
            return .externalHighStakes
        case .workInternal, .techCommunity:
            return .peer
        case .closeFriend, .family, .partner:
            return .casual
        }
    }

    public var defaultPrivacyBand: PrivacyBand {
        switch self {
        case .workInternal, .workClient, .recruitingExec, .unknown:
            return .redactedCloud
        case .techCommunity, .closeFriend, .family, .partner:
            return .redactedCloud
        }
    }

    public var shortcutDigit: Int? {
        switch self {
        case .workInternal: return 1
        case .workClient: return 2
        case .recruitingExec: return 3
        case .techCommunity: return 4
        case .closeFriend: return 5
        case .family: return 6
        case .partner: return 8
        case .unknown: return nil
        }
    }

    public static func fromShortcutDigit(_ digit: Int) -> Domain? {
        switch digit {
        case 1: return .workInternal
        case 2: return .workClient
        case 3: return .recruitingExec
        case 4: return .techCommunity
        case 5: return .closeFriend
        case 6: return .family
        case 8: return .partner
        default: return nil
        }
    }

    public var displayLabel: String {
        switch self {
        case .workInternal: return "work · internal"
        case .workClient: return "work · client"
        case .recruitingExec: return "work · exec"
        case .techCommunity: return "community"
        case .closeFriend: return "friend"
        case .family: return "family"
        case .partner: return "partner · love"
        case .unknown: return "?"
        }
    }

    public var stealthLabel: String {
        switch self {
        case .workInternal: return "w-int"
        case .workClient: return "w-ext"
        case .recruitingExec: return "w-exec"
        case .techCommunity: return "comm"
        case .closeFriend: return "pers"
        case .family: return "fam"
        case .partner: return "p-1"
        case .unknown: return "·"
        }
    }
}

public enum PowerDynamic: String, Codable, Sendable, CaseIterable {
    case externalHighStakes = "external_high_stakes"
    case upward
    case peer
    case casual

    public var strictnessRank: Int {
        switch self {
        case .externalHighStakes: return 3
        case .upward: return 2
        case .peer: return 1
        case .casual: return 0
        }
    }
}

public enum RiskTier: String, Codable, Sendable, CaseIterable {
    case high
    case medium
    case low
}

public enum PrivacyBand: String, Codable, Sendable, CaseIterable {
    case localOnly = "LOCAL_ONLY"
    case redactedCloud = "REDACTED_CLOUD"
    case cloudOk = "CLOUD_OK"

    public var strictnessRank: Int {
        switch self {
        case .localOnly: return 2
        case .redactedCloud: return 1
        case .cloudOk: return 0
        }
    }

    public static func strictest(_ a: PrivacyBand, _ b: PrivacyBand) -> PrivacyBand {
        a.strictnessRank >= b.strictnessRank ? a : b
    }
}

public enum KeyStrength: String, Codable, Sendable {
    case native
    case title
    case ocr
}

public enum ProfileSource: String, Codable, Sendable {
    case defaultStrict = "default_strict"
    case inferred
    case llmAccepted = "llm_accepted"
    case user
}

public enum ChatKind: String, Codable, Sendable {
    case dm
    case group
    case channel
}

public enum ChatPlatform: String, Codable, Sendable {
    case slack
    case telegram
    case whatsapp
    case discord
    case other
}

public struct ToneEnvelope: Codable, Sendable, Equatable {
    public var formalityMin: Double
    public var formalityMax: Double
    public var maxExclamations: Int
    public var allowEmoji: Bool
    public var allowSlang: Bool

    public init(
        formalityMin: Double = 0.4,
        formalityMax: Double = 0.8,
        maxExclamations: Int = 1,
        allowEmoji: Bool = true,
        allowSlang: Bool = false
    ) {
        self.formalityMin = formalityMin
        self.formalityMax = formalityMax
        self.maxExclamations = maxExclamations
        self.allowEmoji = allowEmoji
        self.allowSlang = allowSlang
    }

    public static func `default`(for domain: Domain) -> ToneEnvelope {
        switch domain {
        case .workClient, .recruitingExec, .unknown:
            return ToneEnvelope(formalityMin: 0.6, formalityMax: 0.9, maxExclamations: 1, allowEmoji: false, allowSlang: false)
        case .workInternal:
            return ToneEnvelope(formalityMin: 0.35, formalityMax: 0.75, maxExclamations: 2, allowEmoji: true, allowSlang: false)
        case .techCommunity:
            return ToneEnvelope(formalityMin: 0.3, formalityMax: 0.7, maxExclamations: 2, allowEmoji: true, allowSlang: false)
        case .closeFriend, .family, .partner:
            return ToneEnvelope(formalityMin: 0.0, formalityMax: 0.5, maxExclamations: 5, allowEmoji: true, allowSlang: true)
        }
    }
}

public struct ConversationRef: Codable, Sendable, Equatable {
    public var platform: ChatPlatform
    public var workspace: String?
    public var conversationId: String
    public var title: String
    public var kind: ChatKind
    public var keyStrength: KeyStrength
    public var memberCount: Int?
    public var participantNames: [String]

    public init(
        platform: ChatPlatform,
        workspace: String? = nil,
        conversationId: String,
        title: String,
        kind: ChatKind = .dm,
        keyStrength: KeyStrength = .native,
        memberCount: Int? = nil,
        participantNames: [String] = []
    ) {
        self.platform = platform
        self.workspace = workspace
        self.conversationId = conversationId
        self.title = title
        self.kind = kind
        self.keyStrength = keyStrength
        self.memberCount = memberCount
        self.participantNames = participantNames
    }

    public var entityKey: String {
        let ws = (workspace ?? "default").lowercased()
        return "\(platform.rawValue):\(ws):\(conversationId.lowercased())"
    }

    public var containerKey: String? {
        guard let workspace, !workspace.isEmpty else { return nil }
        return "\(platform.rawValue):container:\(workspace.lowercased())"
    }
}

public struct AudienceProfile: Codable, Sendable, Equatable {
    public var key: String
    public var displayName: String
    public var domain: Domain
    public var powerDynamic: PowerDynamic
    public var privacyBand: PrivacyBand
    public var source: ProfileSource
    public var confidence: Double
    public var toneEnvelope: ToneEnvelope
    public var isIncidentChannel: Bool
    public var ifThenRule: String?
    public var frictionTriggers: [String]
    public var notes: String?
    public var updatedAt: Date

    public init(
        key: String,
        displayName: String,
        domain: Domain = .unknown,
        powerDynamic: PowerDynamic? = nil,
        privacyBand: PrivacyBand? = nil,
        source: ProfileSource = .defaultStrict,
        confidence: Double = 0.0,
        toneEnvelope: ToneEnvelope? = nil,
        isIncidentChannel: Bool = false,
        ifThenRule: String? = nil,
        frictionTriggers: [String] = [],
        notes: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.key = key
        self.displayName = displayName
        self.domain = domain
        self.powerDynamic = powerDynamic ?? domain.defaultPowerDynamic
        self.privacyBand = privacyBand ?? domain.defaultPrivacyBand
        self.source = source
        self.confidence = confidence
        self.toneEnvelope = toneEnvelope ?? ToneEnvelope.default(for: domain)
        self.isIncidentChannel = isIncidentChannel
        self.ifThenRule = ifThenRule
        self.frictionTriggers = frictionTriggers
        self.notes = notes
        self.updatedAt = updatedAt
    }

    public var riskTier: RiskTier {
        if domain == .workClient || domain == .recruitingExec || domain == .unknown || powerDynamic == .externalHighStakes || powerDynamic == .upward {
            return .high
        }
        if domain == .workInternal || domain == .techCommunity {
            return .medium
        }
        return .low
    }
}

// MARK: - Conversation Window & Evaluation

public struct WindowMessage: Codable, Sendable, Equatable {
    public var who: String // "me" or "them"
    public var sender: String?
    public var text: String
    public var timestamp: Date?

    public init(who: String, sender: String? = nil, text: String, timestamp: Date? = nil) {
        self.who = who
        self.sender = sender
        self.text = text
        self.timestamp = timestamp
    }
}

public enum ConversationHeat: String, Codable, Sendable {
    case calm
    case warm
    case heated
}

public enum SeverityClass: String, Codable, Sendable, Comparable {
    case c0 = "C0"
    case c1 = "C1"
    case c2 = "C2"
    case c3 = "C3"

    private var rank: Int {
        switch self {
        case .c0: return 0
        case .c1: return 1
        case .c2: return 2
        case .c3: return 3
        }
    }

    public static func < (lhs: SeverityClass, rhs: SeverityClass) -> Bool {
        lhs.rank < rhs.rank
    }
}

public enum VerdictColor: String, Codable, Sendable {
    case green = "GREEN"
    case yellow = "YELLOW"
    case red = "RED"
}

public enum ReasonCode: String, Codable, Sendable, CaseIterable {
    case burstN = "BURST_N"
    case topicMix = "TOPIC_MIX"
    case registerInformal = "REGISTER_INFORMAL"
    case exclaimExcess = "EXCLAIM_EXCESS"
    case capsExcess = "CAPS_EXCESS"
    case personalInviteOffContext = "PERSONAL_INVITE_OFF_CONTEXT"
    case slurGroup = "SLUR_GROUP"
    case insultPerson = "INSULT_PERSON"
    case provocation = "PROVOCATION"
    case threat = "THREAT"
    case dehumanize = "DEHUMANIZE"
    case riskyAttachment = "RISKY_ATTACHMENT"
    case escalationVsCalm = "ESCALATION_VS_CALM"
    case ignoredDeescalation = "IGNORED_DEESCALATION"
    case badTiming = "BAD_TIMING"
    case afterCallout = "AFTER_CALLOUT"
    case sloganBinary = "SLOGAN_BINARY"
    case moralHighGround = "MORAL_HIGH_GROUND"
    case rightsShield = "RIGHTS_SHIELD"
    case typos = "TYPOS"
    case runOn = "RUN_ON"
    case lengthOver = "LENGTH_OVER"
    case decisionPressure = "DECISION_PRESSURE"
    case prematureCommitment = "PREMATURE_COMMITMENT"
}

public struct ReasonFinding: Codable, Sendable, Equatable {
    public var code: ReasonCode
    public var snippet: String?
    public var detail: String?

    public init(code: ReasonCode, snippet: String? = nil, detail: String? = nil) {
        self.code = code
        self.snippet = snippet
        self.detail = detail
    }
}

public struct EvaluateRequest: Codable, Sendable {
    public var conversation: ConversationRef
    public var draft: String
    public var window: [WindowMessage]
    public var hasAttachment: Bool
    public var isSendIntent: Bool
    public var useLLM: Bool
    public var localTimeISO: String?
    public var customInstructions: String?

    public init(
        conversation: ConversationRef,
        draft: String,
        window: [WindowMessage] = [],
        hasAttachment: Bool = false,
        isSendIntent: Bool = false,
        useLLM: Bool = true,
        localTimeISO: String? = nil,
        customInstructions: String? = nil
    ) {
        self.conversation = conversation
        self.draft = draft
        self.window = window
        self.hasAttachment = hasAttachment
        self.isSendIntent = isSendIntent
        self.useLLM = useLLM
        self.localTimeISO = localTimeISO
        self.customInstructions = customInstructions
    }
}

public enum GateAction: String, Codable, Sendable {
    case pass
    case warnChip = "warn_chip"
    case holdBurstNewline = "hold_burst_newline"
    case interceptPanel = "intercept_panel"
    case interceptHardC3 = "intercept_hard_c3"
    case offerWaitDecision = "offer_wait_decision"
}

public struct DisplayPresentation: Codable, Sendable, Equatable {
    public var stealthMode: Bool
    public var dotStyle: String // "hidden" | "neutral" | "amber" | "muted_alert" | "red"
    public var chipText: String
    public var headline: String
    public var subline: String?
    public var audienceBadge: String

    public init(
        stealthMode: Bool,
        dotStyle: String,
        chipText: String,
        headline: String,
        subline: String? = nil,
        audienceBadge: String
    ) {
        self.stealthMode = stealthMode
        self.dotStyle = dotStyle
        self.chipText = chipText
        self.headline = headline
        self.subline = subline
        self.audienceBadge = audienceBadge
    }
}

public struct TextEdit: Codable, Sendable, Equatable {
    public var oldText: String
    public var newText: String

    public init(oldText: String, newText: String) {
        self.oldText = oldText
        self.newText = newText
    }
}

public struct RewriteResult: Codable, Sendable, Equatable {
    public var rewritten: String
    public var edits: [TextEdit]
    public var mode: String // "minimal_edit" | "condense" | "buy_time"
    public var passedInvariants: Bool
    public var rejectedReasons: [String]
    public var providerId: String
    public var personalizationApplied: Bool?
    public var personalizationConfidence: String?

    public init(
        rewritten: String,
        edits: [TextEdit],
        mode: String,
        passedInvariants: Bool,
        rejectedReasons: [String] = [],
        providerId: String,
        personalizationApplied: Bool? = nil,
        personalizationConfidence: String? = nil
    ) {
        self.rewritten = rewritten
        self.edits = edits
        self.mode = mode
        self.passedInvariants = passedInvariants
        self.rejectedReasons = rejectedReasons
        self.providerId = providerId
        self.personalizationApplied = personalizationApplied
        self.personalizationConfidence = personalizationConfidence
    }
}

public struct DecisionSuggestion: Codable, Sendable, Equatable {
    public var detected: Bool
    public var prompt: String
    public var waitReplyOption: String
    public var suggestedWaitMinutes: Int
    public var relatedMemories: [RetrievedMemory]

    public init(
        detected: Bool,
        prompt: String,
        waitReplyOption: String,
        suggestedWaitMinutes: Int = 60,
        relatedMemories: [RetrievedMemory] = []
    ) {
        self.detected = detected
        self.prompt = prompt
        self.waitReplyOption = waitReplyOption
        self.suggestedWaitMinutes = suggestedWaitMinutes
        self.relatedMemories = relatedMemories
    }
}

public struct EvaluationDecision: Codable, Sendable, Equatable {
    public var verdict: VerdictColor
    public var severity: SeverityClass
    public var action: GateAction
    public var reasons: [ReasonFinding]
    public var roomHeat: ConversationHeat
    public var myUnansweredCount: Int
    public var audience: AudienceProfile
    public var presentation: DisplayPresentation
    public var ifThenReminder: String?
    public var decisionSupport: DecisionSuggestion?
    public var recalledMemories: [RetrievedMemory]
    public var cooldownSeconds: Int
    public var evaluatedByLLM: Bool

    public init(
        verdict: VerdictColor,
        severity: SeverityClass,
        action: GateAction,
        reasons: [ReasonFinding],
        roomHeat: ConversationHeat,
        myUnansweredCount: Int,
        audience: AudienceProfile,
        presentation: DisplayPresentation,
        ifThenReminder: String? = nil,
        decisionSupport: DecisionSuggestion? = nil,
        recalledMemories: [RetrievedMemory] = [],
        cooldownSeconds: Int = 0,
        evaluatedByLLM: Bool = false
    ) {
        self.verdict = verdict
        self.severity = severity
        self.action = action
        self.reasons = reasons
        self.roomHeat = roomHeat
        self.myUnansweredCount = myUnansweredCount
        self.audience = audience
        self.presentation = presentation
        self.ifThenReminder = ifThenRuleOrNil(ifThenReminder)
        self.decisionSupport = decisionSupport
        self.recalledMemories = recalledMemories
        self.cooldownSeconds = cooldownSeconds
        self.evaluatedByLLM = evaluatedByLLM
    }
}

private func ifThenRuleOrNil(_ value: String?) -> String? {
    guard let v = value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return nil }
    return v
}

// MARK: - Second Brain: Portable Memories & Decision Journal

public enum MemoryKind: String, Codable, Sendable, CaseIterable {
    case person
    case rule
    case principle
    case lesson
    case pattern
    case voice
    case context
}

public struct MemoryItem: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var kind: MemoryKind
    public var title: String
    public var content: String
    public var tags: [String]
    public var entityKey: String?
    public var domain: Domain?
    public var importance: Int // 1..5
    public var createdAt: Date
    public var updatedAt: Date
    public var deleted: Bool

    public init(
        id: String = UUID().uuidString.lowercased(),
        kind: MemoryKind,
        title: String,
        content: String,
        tags: [String] = [],
        entityKey: String? = nil,
        domain: Domain? = nil,
        importance: Int = 3,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        deleted: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.content = content
        self.tags = tags
        self.entityKey = entityKey
        self.domain = domain
        self.importance = min(5, max(1, importance))
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deleted = deleted
    }
}

public enum DecisionStatus: String, Codable, Sendable, CaseIterable {
    case open
    case waiting
    case acted
    case declined
    case revisited
}

public enum DecisionActionChoice: String, Codable, Sendable, CaseIterable {
    case undecided
    case actNow = "act_now"
    case wait
    case noAction = "no_action"
}

public struct DecisionRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var situation: String
    public var entityKey: String?
    public var domain: Domain?
    public var choice: DecisionActionChoice
    public var status: DecisionStatus
    public var reasoning: String
    public var waitUntil: Date?
    public var outcome: String?
    public var tags: [String]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString.lowercased(),
        title: String,
        situation: String,
        entityKey: String? = nil,
        domain: Domain? = nil,
        choice: DecisionActionChoice = .undecided,
        status: DecisionStatus = .open,
        reasoning: String = "",
        waitUntil: Date? = nil,
        outcome: String? = nil,
        tags: [String] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.situation = situation
        self.entityKey = entityKey
        self.domain = domain
        self.choice = choice
        self.status = status
        self.reasoning = reasoning
        self.waitUntil = waitUntil
        self.outcome = outcome
        self.tags = tags
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct RetrievedMemory: Codable, Sendable, Equatable {
    public var id: String
    public var sourceType: String // "memory" | "decision" | "doc" | "voice"
    public var title: String
    public var excerpt: String
    public var score: Double
    public var tags: [String]

    public init(id: String, sourceType: String, title: String, excerpt: String, score: Double, tags: [String] = []) {
        self.id = id
        self.sourceType = sourceType
        self.title = title
        self.excerpt = excerpt
        self.score = score
        self.tags = tags
    }
}

// MARK: - Portable Sync Bundle

public struct PortableVaultBundle: Codable, Sendable {
    public var schemaVersion: Int
    public var exportedAt: Date
    public var machineName: String
    public var profiles: [AudienceProfile]
    public var memories: [MemoryItem]
    public var decisions: [DecisionRecord]
    public var openLoops: [OpenLoopItem]
    public var voiceMarkdown: String

    public init(
        schemaVersion: Int = 2,
        exportedAt: Date = Date(),
        machineName: String = Host.current().localizedName ?? "mac",
        profiles: [AudienceProfile],
        memories: [MemoryItem],
        decisions: [DecisionRecord],
        openLoops: [OpenLoopItem] = [],
        voiceMarkdown: String
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.machineName = machineName
        self.profiles = profiles
        self.memories = memories
        self.decisions = decisions
        self.openLoops = openLoops
        self.voiceMarkdown = voiceMarkdown
    }
}

// MARK: - Telemetry (Content-Free)

public struct TelemetryEvent: Codable, Sendable {
    public var timestamp: Date
    public var kind: String // "clean_send" | "burst_hold" | "warn_chip" | "panel_open" | "rewrite_accept" | "override" | "decision_wait" | "panic" | "false_positive"
    public var domain: Domain
    public var severity: SeverityClass
    public var reasonCodes: [ReasonCode]

    public init(timestamp: Date = Date(), kind: String, domain: Domain, severity: SeverityClass, reasonCodes: [ReasonCode] = []) {
        self.timestamp = timestamp
        self.kind = kind
        self.domain = domain
        self.severity = severity
        self.reasonCodes = reasonCodes
    }
}

public struct TelemetrySummary: Codable, Sendable {
    public var totalEvents: Int
    public var cleanFirstReturns: Int
    public var totalSends: Int
    public var cleanFirstReturnRate: Double
    public var burstsHeld: Int
    public var rewritesAccepted: Int
    public var overrides: Int
    public var waitsChosen: Int
    public var panics: Int
    public var falsePositives: Int

    public init(
        totalEvents: Int,
        cleanFirstReturns: Int,
        totalSends: Int,
        cleanFirstReturnRate: Double,
        burstsHeld: Int,
        rewritesAccepted: Int,
        overrides: Int,
        waitsChosen: Int,
        panics: Int,
        falsePositives: Int
    ) {
        self.totalEvents = totalEvents
        self.cleanFirstReturns = cleanFirstReturns
        self.totalSends = totalSends
        self.cleanFirstReturnRate = cleanFirstReturnRate
        self.burstsHeld = burstsHeld
        self.rewritesAccepted = rewritesAccepted
        self.overrides = overrides
        self.waitsChosen = waitsChosen
        self.panics = panics
        self.falsePositives = falsePositives
    }
}

public struct ProactiveRoomBrief: Codable, Sendable, Equatable {
    public var roomTitle: String
    public var audience: AudienceProfile
    public var voiceMode: String // "LEADER" | "CASUAL"
    public var roomMood: String  // "calm" | "pressured" | "tense" | "heated"
    public var recommendedWaitMinutes: Int // 0 = reply now, >0 = wait N min, -1 = skip/silence
    public var waitLabel: String
    public var stealthWaitLabel: String
    public var summary: String
    public var suggestedReply: String
    public var buyTimeReply: String
    public var signalCodes: [ReasonCode]
    public var recalledMemories: [RetrievedMemory]
    public var providerId: String

    public init(
        roomTitle: String,
        audience: AudienceProfile,
        voiceMode: String,
        roomMood: String,
        recommendedWaitMinutes: Int,
        waitLabel: String,
        stealthWaitLabel: String,
        summary: String,
        suggestedReply: String,
        buyTimeReply: String,
        signalCodes: [ReasonCode] = [],
        recalledMemories: [RetrievedMemory] = [],
        providerId: String
    ) {
        self.roomTitle = roomTitle
        self.audience = audience
        self.voiceMode = voiceMode
        self.roomMood = roomMood
        self.recommendedWaitMinutes = recommendedWaitMinutes
        self.waitLabel = waitLabel
        self.stealthWaitLabel = stealthWaitLabel
        self.summary = summary
        self.suggestedReply = suggestedReply
        self.buyTimeReply = buyTimeReply
        self.signalCodes = signalCodes
        self.recalledMemories = recalledMemories
        self.providerId = providerId
    }
}

public struct LiveActiveStatus: Codable, Sendable {
    public var active: Bool
    public var appName: String
    public var roomTitle: String
    public var draftText: String
    public var accessibilityGranted: Bool
    public var screenRecordingGranted: Bool
    public var keyGateRunning: Bool
    public var decision: EvaluationDecision?
    public var proactiveBrief: ProactiveRoomBrief?

    public init(
        active: Bool,
        appName: String,
        roomTitle: String,
        draftText: String = "",
        accessibilityGranted: Bool = false,
        screenRecordingGranted: Bool = false,
        keyGateRunning: Bool = false,
        decision: EvaluationDecision?,
        proactiveBrief: ProactiveRoomBrief? = nil
    ) {
        self.active = active
        self.appName = appName
        self.roomTitle = roomTitle
        self.draftText = draftText
        self.accessibilityGranted = accessibilityGranted
        self.screenRecordingGranted = screenRecordingGranted
        self.keyGateRunning = keyGateRunning
        self.decision = decision
        self.proactiveBrief = proactiveBrief
    }
}

public struct ExtractedSecondBrainUpdates: Codable, Sendable, Equatable {
    public var newOpenLoops: [OpenLoopItem]
    public var solvedLoopIds: [String]
    public var newMemories: [MemoryItem]
    public var providerId: String

    public init(
        newOpenLoops: [OpenLoopItem] = [],
        solvedLoopIds: [String] = [],
        newMemories: [MemoryItem] = [],
        providerId: String = "local"
    ) {
        self.newOpenLoops = newOpenLoops
        self.solvedLoopIds = solvedLoopIds
        self.newMemories = newMemories
        self.providerId = providerId
    }
}

public struct PairingPayload: Codable, Sendable {
    public var macBridgeURL: String
    public var bridgeToken: String
    public var syncServerURL: String
    public var syncVaultId: String
    public var syncKeyBase64: String
    public var syncAuthToken: String
    public var model: String
}

// MARK: - Provider & App Config

public enum LLMProviderKind: String, Codable, Sendable, CaseIterable {
    case openRouter = "openrouter"
    case gemini = "gemini"
    case openAICompatible = "openai_compatible"
    case ollama = "ollama"
}

public struct AppConfig: Codable, Sendable, Equatable {
    public var provider: LLMProviderKind
    public var apiKey: String
    public var model: String
    public var baseURL: String
    public var localFallbackURL: String
    public var localFallbackModel: String
    public var stealthMode: Bool
    public var burstEnabled: Bool
    public var decisionHelperEnabled: Bool
    public var workPrivacyBand: PrivacyBand
    public var quietHoursStart: Int // 21
    public var quietHoursEnd: Int   // 8
    public var hardBlocklist: [String]
    public var vaultPath: String
    public var bridgePort: UInt16
    public var bridgeToken: String
    public var userLanguageHint: String
    public var syncServerURL: String
    public var syncVaultId: String
    public var syncKeyBase64: String
    public var syncAuthToken: String

    public init(
        provider: LLMProviderKind = .openRouter,
        apiKey: String = "",
        model: String = "google/gemini-3.5-flash-lite",
        baseURL: String = "https://openrouter.ai/api/v1",
        localFallbackURL: String = "http://127.0.0.1:11434",
        localFallbackModel: String = "llama3.2",
        stealthMode: Bool = true,
        burstEnabled: Bool = true,
        decisionHelperEnabled: Bool = true,
        workPrivacyBand: PrivacyBand = .redactedCloud,
        quietHoursStart: Int = 21,
        quietHoursEnd: Int = 8,
        hardBlocklist: [String] = [],
        vaultPath: String = AppConfig.defaultVaultPath,
        bridgePort: UInt16 = 48123,
        bridgeToken: String = AppConfig.generateToken(),
        userLanguageHint: String = "pt-BR, en, es",
        syncServerURL: String = "http://127.0.0.1:48200",
        syncVaultId: String = AppConfig.generateToken(),
        syncKeyBase64: String = VaultSyncClient.generateSyncKeyBase64(),
        syncAuthToken: String = AppConfig.generateToken()
    ) {
        self.provider = provider
        self.apiKey = apiKey
        self.model = model
        self.baseURL = baseURL
        self.localFallbackURL = localFallbackURL
        self.localFallbackModel = localFallbackModel
        self.stealthMode = stealthMode
        self.burstEnabled = burstEnabled
        self.decisionHelperEnabled = decisionHelperEnabled
        self.workPrivacyBand = workPrivacyBand
        self.quietHoursStart = quietHoursStart
        self.quietHoursEnd = quietHoursEnd
        self.hardBlocklist = hardBlocklist
        self.vaultPath = vaultPath
        self.bridgePort = bridgePort
        self.bridgeToken = bridgeToken
        self.userLanguageHint = userLanguageHint
        self.syncServerURL = syncServerURL
        self.syncVaultId = syncVaultId
        self.syncKeyBase64 = syncKeyBase64
        self.syncAuthToken = syncAuthToken
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppConfig()
        self.provider = try c.decodeIfPresent(LLMProviderKind.self, forKey: .provider) ?? d.provider
        self.apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? d.apiKey
        self.model = try c.decodeIfPresent(String.self, forKey: .model) ?? d.model
        self.baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? d.baseURL
        self.localFallbackURL = try c.decodeIfPresent(String.self, forKey: .localFallbackURL) ?? d.localFallbackURL
        self.localFallbackModel = try c.decodeIfPresent(String.self, forKey: .localFallbackModel) ?? d.localFallbackModel
        self.stealthMode = try c.decodeIfPresent(Bool.self, forKey: .stealthMode) ?? d.stealthMode
        self.burstEnabled = try c.decodeIfPresent(Bool.self, forKey: .burstEnabled) ?? d.burstEnabled
        self.decisionHelperEnabled = try c.decodeIfPresent(Bool.self, forKey: .decisionHelperEnabled) ?? d.decisionHelperEnabled
        self.workPrivacyBand = try c.decodeIfPresent(PrivacyBand.self, forKey: .workPrivacyBand) ?? d.workPrivacyBand
        self.quietHoursStart = try c.decodeIfPresent(Int.self, forKey: .quietHoursStart) ?? d.quietHoursStart
        self.quietHoursEnd = try c.decodeIfPresent(Int.self, forKey: .quietHoursEnd) ?? d.quietHoursEnd
        self.hardBlocklist = try c.decodeIfPresent([String].self, forKey: .hardBlocklist) ?? d.hardBlocklist
        self.vaultPath = try c.decodeIfPresent(String.self, forKey: .vaultPath) ?? d.vaultPath
        self.bridgePort = try c.decodeIfPresent(UInt16.self, forKey: .bridgePort) ?? d.bridgePort
        self.bridgeToken = try c.decodeIfPresent(String.self, forKey: .bridgeToken) ?? d.bridgeToken
        self.userLanguageHint = try c.decodeIfPresent(String.self, forKey: .userLanguageHint) ?? d.userLanguageHint
        self.syncServerURL = try c.decodeIfPresent(String.self, forKey: .syncServerURL) ?? d.syncServerURL
        self.syncVaultId = try c.decodeIfPresent(String.self, forKey: .syncVaultId) ?? d.syncVaultId
        self.syncKeyBase64 = try c.decodeIfPresent(String.self, forKey: .syncKeyBase64) ?? d.syncKeyBase64
        self.syncAuthToken = try c.decodeIfPresent(String.self, forKey: .syncAuthToken) ?? d.syncAuthToken
    }

    public static var defaultVaultPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/.comm-harness-vault"
    }

    public static func generateToken() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }
}
