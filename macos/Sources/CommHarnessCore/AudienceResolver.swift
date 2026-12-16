import Foundation

public struct AudienceResolver: Sendable {
    private let profilesByKey: [String: AudienceProfile]
    private let profilesByName: [String: [AudienceProfile]]
    private let defaultWorkPrivacyBand: PrivacyBand

    public init(profiles: [AudienceProfile], defaultWorkPrivacyBand: PrivacyBand = .redactedCloud) {
        self.profilesByKey = Dictionary(uniqueKeysWithValues: profiles.map { ($0.key.lowercased(), $0) })
        var byName: [String: [AudienceProfile]] = [:]
        for p in profiles {
            let norm = p.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !norm.isEmpty {
                byName[norm, default: []].append(p)
            }
        }
        self.profilesByName = byName
        self.defaultWorkPrivacyBand = defaultWorkPrivacyBand
    }

    public func resolve(_ ref: ConversationRef) -> AudienceProfile {
        // 1. Exact entity key match
        var resolved: AudienceProfile
        if let exact = profilesByKey[ref.entityKey.lowercased()] {
            resolved = exact
        } else if let cKey = ref.containerKey?.lowercased(), let container = profilesByKey[cKey] {
            // 2. Container inheritance (workspace / server / group)
            resolved = AudienceProfile(
                key: ref.entityKey,
                displayName: ref.title,
                domain: container.domain,
                powerDynamic: container.powerDynamic,
                privacyBand: container.privacyBand,
                source: container.source == .user ? .inferred : container.source,
                confidence: max(0.8, container.confidence),
                toneEnvelope: container.toneEnvelope,
                isIncidentChannel: container.isIncidentChannel,
                ifThenRule: container.ifThenRule,
                frictionTriggers: container.frictionTriggers
            )
        } else {
            // 3. Lightweight deterministic heuristics (no content inspection)
            resolved = inferHeuristically(ref)
        }

        // 4. Group strictest-member-in-the-room tightening (never loosens!)
        if ref.kind == .group || ref.kind == .channel {
            for participant in ref.participantNames {
                let norm = participant.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard let matches = profilesByName[norm] else { continue }
                for member in matches {
                    if member.powerDynamic.strictnessRank > resolved.powerDynamic.strictnessRank {
                        resolved.powerDynamic = member.powerDynamic
                        if member.domain == .workClient || member.domain == .recruitingExec {
                            resolved.domain = member.domain
                            resolved.toneEnvelope = ToneEnvelope.default(for: member.domain)
                        }
                    }
                    resolved.privacyBand = PrivacyBand.strictest(resolved.privacyBand, member.privacyBand)
                }
            }
        }

        // 5. Work sphere privacy floor from user config
        if resolved.domain.sphere == .work {
            resolved.privacyBand = PrivacyBand.strictest(resolved.privacyBand, defaultWorkPrivacyBand)
        }

        return resolved
    }

    private func inferHeuristically(_ ref: ConversationRef) -> AudienceProfile {
        let lowerTitle = ref.title.lowercased()
        let isIncident = lowerTitle.contains("incident") || lowerTitle.contains("incidente") || lowerTitle.contains("war-room") || lowerTitle.contains("sev1") || lowerTitle.contains("alert")

        if ref.platform == .slack {
            let isClient = lowerTitle.contains("client") || lowerTitle.contains("cliente") || lowerTitle.contains("ext-") || lowerTitle.contains("partner")
            let domain: Domain = isClient ? .workClient : .workInternal
            return AudienceProfile(
                key: ref.entityKey,
                displayName: ref.title,
                domain: domain,
                privacyBand: defaultWorkPrivacyBand,
                source: .inferred,
                confidence: isClient ? 0.72 : 0.65,
                isIncidentChannel: isIncident
            )
        }

        if ref.platform == .discord {
            return AudienceProfile(
                key: ref.entityKey,
                displayName: ref.title,
                domain: .techCommunity,
                privacyBand: .redactedCloud,
                source: .inferred,
                confidence: 0.62,
                isIncidentChannel: isIncident
            )
        }

        // Telegram / WhatsApp unknown chats default to UNKNOWN_STRICT until user taps 1..6
        return AudienceProfile(
            key: ref.entityKey,
            displayName: ref.title,
            domain: .unknown,
            powerDynamic: .externalHighStakes,
            privacyBand: defaultWorkPrivacyBand,
            source: .defaultStrict,
            confidence: 0.3,
            isIncidentChannel: isIncident
        )
    }
}
