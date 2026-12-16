import CommHarnessCore
import SwiftUI

public enum OrgRolePreset: String, CaseIterable, Identifiable {
    case boss = "Boss / Manager"
    case exec = "Exec / Leadership"
    case teammate = "Direct Teammate"
    case otherTeam = "Other Team"
    case client = "Client / External"
    case community = "Community"
    case partner = "Partner / Love Life"
    case friendFamily = "Friend / Family"

    public var id: String { rawValue }

    public var domain: Domain {
        switch self {
        case .boss, .teammate, .otherTeam: return .workInternal
        case .exec: return .recruitingExec
        case .client: return .workClient
        case .community: return .techCommunity
        case .partner: return .partner
        case .friendFamily: return .closeFriend
        }
    }

    public var powerDynamic: PowerDynamic {
        switch self {
        case .boss: return .upward
        case .exec, .client: return .externalHighStakes
        case .teammate, .otherTeam, .community: return .peer
        case .partner, .friendFamily: return .casual
        }
    }

    public var defaultGoalHint: String {
        switch self {
        case .boss: return "Bottom line up front, concise, zero defensiveness"
        case .exec: return "Executive brief, trade-offs & options, never vent"
        case .teammate: return "Direct, collaborative, keep heat low on bugs"
        case .otherTeam: return "Clear context, no jargon, assume good intent"
        case .client: return "Polished, never commit scope/dates on the spot"
        case .community: return "Screenshots live forever; answer points, skip slogans"
        case .partner: return "Warm, honest, pause before reacting when tense; track open commitments"
        case .friendFamily: return "Relaxed & natural"
        }
    }
}

public struct PeopleMapView: View {
    @ObservedObject var vm: AppViewModel

    @State private var name: String = ""
    @State private var teamOrWorkspace: String = ""
    @State private var role: OrgRolePreset = .boss
    @State private var commNotes: String = ""
    @State private var ifThenRule: String = ""
    @State private var frictionTriggers: String = ""
    @State private var filterText: String = ""

    public init(vm: AppViewModel) {
        self.vm = vm
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("People & Teams Map (Portable Across Mac + Android)")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Map your boss, teammates, other teams, and clients once. Whenever their name shows up in Slack, Telegram, or a screen scan, the harness automatically adjusts the room envelope and recalls your notes.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                // Quick-add form
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("Person or team name (e.g. 'Sarah', 'Design Team', '#payments')", text: $name)
                            .textFieldStyle(.roundedBorder)
                        TextField("Company / Team (optional)", text: $teamOrWorkspace)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 170)
                    }

                    // Role chips
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(OrgRolePreset.allCases) { preset in
                                Button(preset.rawValue) {
                                    role = preset
                                }
                                .buttonStyle(.bordered)
                                .tint(role == preset ? .accentColor : .secondary)
                                .controlSize(.small)
                            }
                        }
                    }

                    Text("Default stance for \(role.rawValue): \(role.defaultGoalHint)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)

                    TextField("How to talk to them (e.g. 'Hates surprises on Friday, likes bullet points')", text: $commNotes)
                        .textFieldStyle(.roundedBorder)

                    HStack(spacing: 8) {
                        TextField("My if-then rule (e.g. 'If they push on deadline -> wait 1h before answering')", text: $ifThenRule)
                            .textFieldStyle(.roundedBorder)
                        TextField("Friction triggers (comma sep: deadline, scope)", text: $frictionTriggers)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 210)
                    }

                    HStack {
                        Spacer()
                        Button("Add to People Map") {
                            Task { await savePerson() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(10)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))

                Divider()

                // Existing mapped people & teams
                HStack {
                    Text("Mapped People & Rooms (\(filteredProfiles.count))")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    TextField("Filter…", text: $filterText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                        .controlSize(.small)
                }

                if filteredProfiles.isEmpty {
                    Text("No people or teams mapped yet. Start by adding your boss, 2-3 close teammates, and any other team you talk to often.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    ForEach(filteredProfiles, id: \.key) { profile in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(profile.displayName)
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text(profile.powerDynamic.rawValue)
                                    .font(.system(size: 10, design: .monospaced))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(badgeColor(for: profile.powerDynamic).opacity(0.16), in: Capsule())
                                Text(profile.domain.displayLabel)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("risk: \(profile.riskTier.rawValue)")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            if let notes = profile.notes, !notes.isEmpty {
                                Text(notes).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            if let rule = profile.ifThenRule, !rule.isEmpty {
                                Text("If-then: \(rule)").font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
        .task { await vm.refresh() }
    }

    private var filteredProfiles: [AudienceProfile] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let list = vm.profiles
        if q.isEmpty { return list }
        return list.filter {
            $0.displayName.lowercased().contains(q)
                || ($0.notes?.lowercased().contains(q) ?? false)
                || $0.domain.rawValue.lowercased().contains(q)
                || $0.powerDynamic.rawValue.lowercased().contains(q)
        }
    }

    private func badgeColor(for power: PowerDynamic) -> Color {
        switch power {
        case .externalHighStakes: return .red
        case .upward: return .orange
        case .peer: return .blue
        case .casual: return .green
        }
    }

    private func savePerson() async {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }

        let ws = teamOrWorkspace.trimmingCharacters(in: .whitespacesAndNewlines)
        let slug = trimmedName.lowercased().replacingOccurrences(of: #"\s+"#, with: "-", options: .regularExpression)
        let key = "org:\(ws.isEmpty ? "default" : ws.lowercased()):\(slug)"
        let triggers = frictionTriggers
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let cleanNotes = commNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRule = ifThenRule.trimmingCharacters(in: .whitespacesAndNewlines)

        let profile = AudienceProfile(
            key: key,
            displayName: trimmedName,
            domain: role.domain,
            powerDynamic: role.powerDynamic,
            privacyBand: role.domain.sphere == .work ? vm.config.workPrivacyBand : .redactedCloud,
            source: .user,
            confidence: 1.0,
            toneEnvelope: ToneEnvelope.default(for: role.domain),
            isIncidentChannel: false,
            ifThenRule: cleanRule.isEmpty ? nil : cleanRule,
            frictionTriggers: triggers,
            notes: cleanNotes.isEmpty ? role.defaultGoalHint : cleanNotes,
            updatedAt: Date()
        )

        await vm.saveMappedPerson(profile: profile, roleLabel: role.rawValue, teamLabel: ws)

        name = ""
        commNotes = ""
        ifThenRule = ""
        frictionTriggers = ""
    }
}
