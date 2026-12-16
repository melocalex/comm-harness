import Foundation

// MARK: - M2: Verified Audience Constraints & Live Capability Matrix

public enum VerifiedAudienceClass: String, Codable, Sendable, Equatable {
    case confirmedExternal = "confirmed_external"
    case sharedChannel = "shared_channel"
    case sensitiveInternal = "sensitive_internal"
    case verifiedInternal = "verified_internal"
    case unknownMembership = "unknown_membership"
}

public enum RouteCapabilityState: String, Codable, Sendable, Equatable {
    case activelyProtected = "Actively protected"
    case advisory = "Advisory"
    case unavailable = "Unavailable"
}

public struct RouteCapabilityRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(platform):\(route)" }
    public var platform: String
    public var route: String
    public var state: RouteCapabilityState
    public var reason: String
    public var recoveryAction: String?
    public var updatedAt: Date

    public init(
        platform: String,
        route: String,
        state: RouteCapabilityState,
        reason: String,
        recoveryAction: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.platform = platform
        self.route = route
        self.state = state
        self.reason = reason
        self.recoveryAction = recoveryAction
        self.updatedAt = updatedAt
    }
}

public struct SlackChannelVerification: Codable, Sendable, Equatable {
    public var channelId: String
    public var channelName: String
    public var isExtShared: Bool
    public var hasRestrictedGuest: Bool
    public var hasBotOrApp: Bool
    public var hasExecutiveOrHR: Bool
    public var memberCountObserved: Int
    public var paginationComplete: Bool
    public var partialAccessReasons: [String]
    public var audienceClass: VerifiedAudienceClass
    public var explanation: String
}

public struct GmailAudienceVerification: Codable, Sendable, Equatable {
    public var uniqueRecipients: [String]
    public var externalRecipients: [String]
    public var unknownDomainRecipients: [String]
    public var hasBcc: Bool
    public var isReplyAll: Bool
    public var audienceClass: VerifiedAudienceClass
    public var summaryBadge: String
}

public enum AudienceVerifier {
    /// Evaluates Slack channel audience using the strictest verified member/channel constraint.
    /// Separates is_ext_shared, is_restricted (guest), verified org domains, and incomplete pagination.
    public static func verifySlackChannel(
        channelId: String,
        channelName: String,
        isExtShared: Bool,
        members: [SlackMemberInfo],
        paginationComplete: Bool,
        partialAccessReasons: [String],
        confirmedInternalDomains: [String],
        sensitiveUserIds: Set<String> = []
    ) -> SlackChannelVerification {
        let internalDomainSet = Set(confirmedInternalDomains.map { $0.lowercased() })
        let hasGuest = members.contains { $0.isRestricted || $0.isUltraRestricted }
        let hasExternalEmail = members.contains { m in
            guard let email = m.email?.lowercased(), let dom = email.split(separator: "@").last.map(String.init) else {
                return false
            }
            return !internalDomainSet.isEmpty && !internalDomainSet.contains(dom)
        }
        let hasBot = members.contains { $0.isBot }
        let hasExecOrHR = members.contains { sensitiveUserIds.contains($0.id) }

        let audienceClass: VerifiedAudienceClass
        let explanation: String

        if isExtShared {
            audienceClass = .sharedChannel
            explanation = "External shared channel (Slack Connect) — External / Leader profile active."
        } else if hasGuest || hasExternalEmail {
            audienceClass = .confirmedExternal
            explanation = "External guest in room — strictest External / Leader profile active."
        } else if !paginationComplete || !partialAccessReasons.isEmpty {
            audienceClass = .unknownMembership
            explanation = "Incomplete member roster — keeping cautious safeguards active."
        } else if hasExecOrHR {
            audienceClass = .sensitiveInternal
            explanation = "Executive or HR participant in room — Leader profile active."
        } else {
            audienceClass = .verifiedInternal
            explanation = "Verified internal room (\(members.count) members)."
        }

        return SlackChannelVerification(
            channelId: channelId,
            channelName: channelName,
            isExtShared: isExtShared,
            hasRestrictedGuest: hasGuest || hasExternalEmail,
            hasBotOrApp: hasBot,
            hasExecutiveOrHR: hasExecOrHR,
            memberCountObserved: members.count,
            paginationComplete: paginationComplete,
            partialAccessReasons: partialAccessReasons,
            audienceClass: audienceClass,
            explanation: explanation
        )
    }

    /// Evaluates Gmail recipient set (To + Cc + Bcc) without revealing Bcc in reply copy.
    public static func verifyGmailRecipients(
        to: [String],
        cc: [String],
        bcc: [String],
        isReplyAll: Bool,
        confirmedInternalDomains: [String]
    ) -> GmailAudienceVerification {
        let internalSet = Set(confirmedInternalDomains.map { $0.lowercased() })
        let all = Array(Set((to + cc + bcc).map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { $0.contains("@") })).sorted()
        var external: [String] = []
        var unknown: [String] = []

        for email in all {
            guard let dom = email.split(separator: "@").last.map(String.init) else {
                unknown.append(email)
                continue
            }
            if internalSet.isEmpty {
                unknown.append(email)
            } else if !internalSet.contains(dom) {
                external.append(email)
            }
        }

        let audienceClass: VerifiedAudienceClass
        if !external.isEmpty {
            audienceClass = .confirmedExternal
        } else if !unknown.isEmpty {
            audienceClass = .unknownMembership
        } else {
            audienceClass = .verifiedInternal
        }

        let prefix = isReplyAll ? "Reply all" : "Reply"
        let badge: String
        if !external.isEmpty {
            badge = "\(prefix) · \(all.count) recipients · \(external.count) external"
        } else if !unknown.isEmpty {
            badge = "\(prefix) · \(all.count) recipients · domain unverified"
        } else {
            badge = "\(prefix) · \(all.count) internal"
        }

        return GmailAudienceVerification(
            uniqueRecipients: all,
            externalRecipients: external,
            unknownDomainRecipients: unknown,
            hasBcc: !bcc.isEmpty,
            isReplyAll: isReplyAll,
            audienceClass: audienceClass,
            summaryBadge: badge
        )
    }
}

public struct SlackMemberInfo: Codable, Sendable, Equatable {
    public var id: String
    public var displayName: String
    public var email: String?
    public var isRestricted: Bool
    public var isUltraRestricted: Bool
    public var isBot: Bool

    public init(
        id: String,
        displayName: String,
        email: String? = nil,
        isRestricted: Bool = false,
        isUltraRestricted: Bool = false,
        isBot: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.email = email
        self.isRestricted = isRestricted
        self.isUltraRestricted = isUltraRestricted
        self.isBot = isBot
    }
}
