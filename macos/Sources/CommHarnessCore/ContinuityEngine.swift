import Foundation

// MARK: - M4: Continuity Engine (Today Inbox, Commitments & Contradictions, Personal Rules, Feedback, Weekly Review)

public enum InboxItemSourceKind: String, Codable, Sendable {
    case locallyObserved = "locally_observed"
    case providerBacked = "provider_backed"
}

public enum InboxItemCategory: String, Codable, Sendable {
    case directQuestion = "for_me"
    case waitingOnMe = "waiting_on_me"
    case waitingOnOthers = "waiting_on_others"
    case deferred = "later"
    case conflictFollowUp = "conflict"
}

public struct TodayInboxItem: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var accountId: String
    public var platform: String
    public var conversationId: String
    public var threadId: String?
    public var title: String
    public var summary: String
    public var category: InboxItemCategory
    public var sourceKind: InboxItemSourceKind
    public var dueAt: Date?
    public var impactScore: Int // 1..5
    public var priorityReason: String
    public var sourceLink: String?
    public var dismissed: Bool
    public var withdrawn: Bool

    public init(
        id: String,
        accountId: String,
        platform: String,
        conversationId: String,
        threadId: String? = nil,
        title: String,
        summary: String,
        category: InboxItemCategory,
        sourceKind: InboxItemSourceKind,
        dueAt: Date? = nil,
        impactScore: Int = 3,
        priorityReason: String,
        sourceLink: String? = nil,
        dismissed: Bool = false,
        withdrawn: Bool = false
    ) {
        self.id = id
        self.accountId = accountId
        self.platform = platform
        self.conversationId = conversationId
        self.threadId = threadId
        self.title = title
        self.summary = summary
        self.category = category
        self.sourceKind = sourceKind
        self.dueAt = dueAt
        self.impactScore = impactScore
        self.priorityReason = priorityReason
        self.sourceLink = sourceLink
        self.dismissed = dismissed
        self.withdrawn = withdrawn
    }
}

public enum CommitmentClassification: String, Codable, Sendable {
    case commitment
    case conditionalOffer = "conditional_offer"
    case refusal
    case request
    case proposal
    case othersPromise = "others_promise"
}

public enum CommitmentStatus: String, Codable, Sendable {
    case accepted
    case waiting
    case delegated
    case renegotiated
    case done
    case cancelled
    case reopened
}

public struct TrackedCommitment: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var accountId: String
    public var audienceKey: String
    public var projectKey: String
    public var owner: String
    public var counterparty: String
    public var summary: String
    public var classification: CommitmentClassification
    public var deadlineText: String?
    public var deadlineISO: Date?
    public var timeZoneId: String
    public var status: CommitmentStatus
    public var sourceLink: String?
    public var confirmedByUser: Bool

    public init(
        id: String = UUID().uuidString.lowercased(),
        accountId: String,
        audienceKey: String,
        projectKey: String,
        owner: String,
        counterparty: String,
        summary: String,
        classification: CommitmentClassification,
        deadlineText: String? = nil,
        deadlineISO: Date? = nil,
        timeZoneId: String = TimeZone.current.identifier,
        status: CommitmentStatus = .accepted,
        sourceLink: String? = nil,
        confirmedByUser: Bool = false
    ) {
        self.id = id
        self.accountId = accountId
        self.audienceKey = audienceKey
        self.projectKey = projectKey
        self.owner = owner
        self.counterparty = counterparty
        self.summary = summary
        self.classification = classification
        self.deadlineText = deadlineText
        self.deadlineISO = deadlineISO
        self.timeZoneId = timeZoneId
        self.status = status
        self.sourceLink = sourceLink
        self.confirmedByUser = confirmedByUser
    }
}

public struct CommitmentContradiction: Codable, Sendable, Equatable {
    public var existingCommitmentId: String
    public var confidence: String // "confirmed_conflict" | "possible_conflict"
    public var privateExplanation: String // Never quotes other clients' details into outgoing replies
    public var sourceLink: String?
}

public enum PersonalRuleMode: String, Codable, Sendable {
    case shadow
    case advise
    case hold
}

public struct PersonalRule: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var ownerPhrase: String
    public var triggerKeywords: [String]
    public var audienceFilter: String // "public_group" | "external" | "any"
    public var mode: PersonalRuleMode
    public var priority: Int
    public var expiresAt: Date?
    public var pausedUntil: Date?
    public var matchingExample: String
    public var nonMatchingExample: String

    public init(
        id: String = UUID().uuidString.lowercased(),
        ownerPhrase: String,
        triggerKeywords: [String],
        audienceFilter: String = "any",
        mode: PersonalRuleMode = .advise,
        priority: Int = 50,
        expiresAt: Date? = nil,
        pausedUntil: Date? = nil,
        matchingExample: String = "",
        nonMatchingExample: String = ""
    ) {
        self.id = id
        self.ownerPhrase = ownerPhrase
        self.triggerKeywords = triggerKeywords
        self.audienceFilter = audienceFilter
        self.mode = mode
        self.priority = priority
        self.expiresAt = expiresAt
        self.pausedUntil = pausedUntil
        self.matchingExample = matchingExample
        self.nonMatchingExample = nonMatchingExample
    }
}

public enum FeedbackRating: String, Codable, Sendable {
    case helpful
    case falseAlarm = "false_alarm"
    case wrongContext = "wrong_context"
    case doesntSoundLikeMe = "doesnt_sound_like_me"
}

public struct WeeklyReviewSummary: Codable, Sendable, Equatable {
    public var totalReviewedDrafts: Int
    public var holdsTriggered: Int
    public var rewritesAccepted: Int
    public var overridesCount: Int
    public var selfReportedRegrets: Int
    public var ratedWarningsCount: Int
    public var falseAlarmsCount: Int
    public var unwantedSofteningCount: Int
    public var missedHostilityCount: Int
    public var openCommitmentsCount: Int
    public var sampleCoverageNote: String
}

public enum ContinuityEngine {
    /// Deduplicates verified identical threads across Slack Desktop & Slack Web, excludes withdrawn/dismissed items,
    /// and ranks direct asks, explicit deadlines, and impact above raw unread volume.
    public static func buildTodayInbox(items: [TodayInboxItem]) -> [TodayInboxItem] {
        var deduped: [String: TodayInboxItem] = [:]
        for item in items where !item.dismissed && !item.withdrawn {
            let platformFamily = item.platform.hasPrefix("slack") ? "slack" : item.platform
            let key = "\(item.accountId):\(platformFamily):\(item.conversationId):\(item.threadId ?? "root"):\(item.category.rawValue)"
            if let existing = deduped[key] {
                // Prefer provider-backed over locally observed when deduplicating Desktop vs Web
                if item.sourceKind == .providerBacked && existing.sourceKind == .locallyObserved {
                    deduped[key] = item
                }
            } else {
                deduped[key] = item
            }
        }

        return deduped.values.sorted { a, b in
            let scoreA = rankScore(a)
            let scoreB = rankScore(b)
            if scoreA != scoreB { return scoreA > scoreB }
            return (a.dueAt ?? .distantFuture) < (b.dueAt ?? .distantFuture)
        }
    }

    private static func rankScore(_ item: TodayInboxItem) -> Int {
        var s = item.impactScore * 10
        if item.category == .directQuestion { s += 25 }
        if item.category == .conflictFollowUp { s += 20 }
        if let due = item.dueAt, due <= Date().addingTimeInterval(86_400) { s += 30 }
        return s
    }

    /// Classifies candidate commitment wording without over-claiming certainty.
    public static func classifyCommitmentCandidate(text: String) -> CommitmentClassification {
        let lower = text.folding(options: .diacriticInsensitive, locale: .current).lowercased()
        if lower.contains("can't do") || lower.contains("cannot do") || lower.contains("nao consigo") || lower.contains("no puedo") {
            return .refusal
        }
        if lower.contains("maybe ") || lower.contains("talvez") || lower.contains("if we ") || lower.contains("se a gente") {
            return .conditionalOffer
        }
        if lower.contains("?") { return .request }
        if lower.range(of: #"\b(nao vou|nao faco|nao entrego|i won.t|i will not|no puedo)\b"#, options: .regularExpression) != nil { return .refusal }
        if lower.range(of: #"\b(faco (isso )?(hoje|amanha)|entrego (isso )?(hoje|amanha)|vou checar e te falo|i[’\x27]ll (do it|deliver) (today|tomorrow)|lo entrego (hoy|manana))\b"#, options: .regularExpression) != nil { return .commitment }
        if lower.contains("pode deixar comigo") || lower.contains("te confirmo ate") || lower.contains("i'll ship") || lower.contains("entrego sexta") {
            return .commitment
        }
        return .proposal
    }

    /// Checks a candidate commitment against open commitments in the SAME account (strict isolation:
    /// two accounts with the same project name never cross-contaminate!).
    public static func detectContradictions(
        candidateText: String,
        accountId: String,
        projectKey: String,
        existing: [TrackedCommitment]
    ) -> [CommitmentContradiction] {
        let cls = classifyCommitmentCandidate(text: candidateText)
        let lower = candidateText.folding(options: .diacriticInsensitive, locale: .current).lowercased()
        var out: [CommitmentContradiction] = []

        for item in existing where item.accountId == accountId && item.status != .done && item.status != .cancelled {
            guard item.projectKey.lowercased() == projectKey.lowercased() else { continue }
            let existingDeadline = (item.deadlineText ?? "").lowercased()

            if cls == .refusal && !existingDeadline.isEmpty && lower.contains(existingDeadline) {
                out.append(CommitmentContradiction(
                    existingCommitmentId: item.id,
                    confidence: "confirmed_conflict",
                    privateExplanation: "Earlier commitment on \(projectKey) promised \(existingDeadline). Confirm whether this supersedes it.",
                    sourceLink: item.sourceLink
                ))
            } else if cls == .commitment && !existingDeadline.isEmpty && !lower.contains(existingDeadline) &&
                        (lower.contains("monday") || lower.contains("tuesday") || lower.contains("friday") || lower.contains("sexta") || lower.contains("segunda")) {
                out.append(CommitmentContradiction(
                    existingCommitmentId: item.id,
                    confidence: "possible_conflict",
                    privateExplanation: "Possible date conflict with an open commitment on \(projectKey) (\(existingDeadline)).",
                    sourceLink: item.sourceLink
                ))
            }
        }
        return out
    }

    /// Compiles a plain-language owner rule into an inspectable, previewable PersonalRule.
    public static func compilePlainLanguageRule(_ phrase: String) -> PersonalRule {
        let lower = phrase.lowercased()
        if lower.contains("criticize") && lower.contains("public") {
            return PersonalRule(
                ownerPhrase: phrase,
                triggerKeywords: ["broke", "sloppy", "your fault", "missed deadline", "makes no sense"],
                audienceFilter: "public_group",
                mode: .advise,
                priority: 10,
                matchingExample: "You broke staging again in #engineering",
                nonMatchingExample: "Staging tests failed on commit 3fa1; checking logs"
            )
        }
        return PersonalRule(
            ownerPhrase: phrase,
            triggerKeywords: lower.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 4 }.prefix(4).map { $0 },
            audienceFilter: lower.contains("external") ? "external" : "any",
            mode: .shadow,
            priority: 50,
            matchingExample: phrase,
            nonMatchingExample: "Ordinary status update"
        )
    }

    /// Seven built-in editable rule templates from Section 12B.
    public static let builtInRuleTemplates: [PersonalRule] = [
        compilePlainLanguageRule("If I'm about to criticize a teammate in public, ask me to review it first."),
        PersonalRule(ownerPhrase: "Suggest a call when a back-and-forth gets heated", triggerKeywords: ["unfair", "always", "ridiculous"], audienceFilter: "any", mode: .advise),
        PersonalRule(ownerPhrase: "Check workload before promising dates", triggerKeywords: ["sim, consigo", "i'll do it tonight", "by friday"], audienceFilter: "any", mode: .advise),
        PersonalRule(ownerPhrase: "Hold late-night nonurgent commitments", triggerKeywords: ["fechado", "i commit", "guaranteed"], audienceFilter: "external", mode: .hold),
        PersonalRule(ownerPhrase: "Pause blame/accusations before sending", triggerKeywords: ["your fault", "nobody read", "culpa sua"], audienceFilter: "any", mode: .advise),
        PersonalRule(ownerPhrase: "Buffer three unanswered messages in a row", triggerKeywords: ["burst"], audienceFilter: "any", mode: .advise),
        PersonalRule(ownerPhrase: "Keep internal disagreements out of external rooms", triggerKeywords: ["infra is a mess", "bagunca interna"], audienceFilter: "external", mode: .hold),
    ]

    /// Voluntary weekly review with honest denominators (never equates silence with success or override with regret).
    public static func computeWeeklyReview(
        reviewedDrafts: Int,
        holds: Int,
        rewritesAccepted: Int,
        overrides: Int,
        selfReportedRegrets: Int,
        ratings: [FeedbackRating],
        unwantedSoftening: Int,
        missedHostility: Int,
        openCommitments: Int
    ) -> WeeklyReviewSummary {
        let falseAlarms = ratings.filter { $0 == .falseAlarm }.count
        return WeeklyReviewSummary(
            totalReviewedDrafts: reviewedDrafts,
            holdsTriggered: holds,
            rewritesAccepted: rewritesAccepted,
            overridesCount: overrides,
            selfReportedRegrets: selfReportedRegrets,
            ratedWarningsCount: ratings.count,
            falseAlarmsCount: falseAlarms,
            unwantedSofteningCount: unwantedSoftening,
            missedHostilityCount: missedHostility,
            openCommitmentsCount: openCommitments,
            sampleCoverageNote: "Counts reflect observed local drafts only (\(reviewedDrafts) drafts, \(ratings.count) rated warnings). Missing data is not counted as zero."
        )
    }
}
