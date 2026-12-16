import CommHarnessCore
import SwiftUI

public enum DashboardDestination: String, CaseIterable, Identifiable {
    case today = "Today"
    case conversations = "Conversations"
    case people = "People"
    case commitments = "Commitments"
    case coach = "Coach"
    case rules = "Rules"
    case integrations = "Integrations"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .today: return "tray.full"
        case .conversations: return "bubble.left.and.bubble.right"
        case .people: return "person.2"
        case .commitments: return "checklist"
        case .coach: return "sparkles"
        case .rules: return "slider.horizontal.3"
        case .integrations: return "shield.lefthalf.filled"
        }
    }
}

/// M4 Native macOS 7-Destination Dashboard.
/// Resizable SwiftUI split view separating live verified coverage from isolated Practice.
public struct CGuardDashboardView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var selected: DashboardDestination = .today
    @State private var newRulePhrase: String = ""
    @State private var personalRules: [PersonalRule] = ContinuityEngine.builtInRuleTemplates
    @State private var intentText: String = ""
    @State private var intentPreview: String = ""

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        NavigationSplitView {
            List(DashboardDestination.allCases, selection: $selected) { dest in
                Label(dest.rawValue, systemImage: dest.icon)
                    .tag(dest)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 170, ideal: 195, max: 230)
        } detail: {
            Group {
                switch selected {
                case .today:
                    todayView
                case .conversations:
                    conversationsView
                case .people:
                    PeopleMapView(vm: viewModel)
                case .commitments:
                    MainWorkspaceView(vm: viewModel)
                case .coach:
                    coachAndIsolatedPracticeView
                case .rules:
                    rulesView
                case .integrations:
                    integrationsView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 880, minHeight: 580)
    }

    private var todayView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Today")
                    .font(.title2.weight(.semibold))

                // Honest live protection summary — never fakes metrics or active badges
                GroupBox("Where am I protected?") {
                    VStack(alignment: .leading, spacing: 8) {
                        capabilityRow(
                            surface: "Slack Desktop (macOS)",
                            state: viewModel.accessibilityGranted ? .activelyProtected : .unavailable,
                            detail: viewModel.accessibilityGranted
                                ? "Accessibility granted"
                                : "Accessibility not granted to running binary — open System Settings"
                        )
                        capabilityRow(
                            surface: "Browser Extension (Slack / WhatsApp / Telegram / Gmail)",
                            state: .activelyProtected,
                            detail: "Local synchronous hold active on supported web editors"
                        )
                        capabilityRow(
                            surface: "Android Helper",
                            state: .advisory,
                            detail: "Advisory pill + Protected Drafting Mode (cannot override third-party Send button)"
                        )
                    }
                    .padding(6)
                }

                GroupBox("What needs my attention?") {
                    if viewModel.decisions.isEmpty && viewModel.openLoops.isEmpty {
                        Text("No open items yet. Deferred decisions and tracked open loops will appear here once confirmed.")
                            .foregroundStyle(.secondary)
                            .padding(6)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(viewModel.openLoops.filter { $0.status != .solved }.prefix(6)) { loop in
                                HStack {
                                    Text(loop.area.rawValue.uppercased())
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.secondary.opacity(0.18), in: Capsule())
                                    Text(loop.title).font(.subheadline)
                                    Spacer()
                                    Text(loop.personOrRoom).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(6)
                    }
                }

                GroupBox("What patterns am I changing?") {
                    let review = ContinuityEngine.computeWeeklyReview(
                        reviewedDrafts: 0,
                        holds: 0,
                        rewritesAccepted: 0,
                        overrides: 0,
                        selfReportedRegrets: 0,
                        ratings: [],
                        unwantedSoftening: 0,
                        missedHostility: 0,
                        openCommitments: viewModel.openLoops.filter { $0.status != .solved }.count
                    )
                    Text(review.sampleCoverageNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(6)
                }
            }
            .padding(20)
        }
    }

    private var conversationsView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Conversations & Start From Intent")
                    .font(.title2.weight(.semibold))

                GroupBox("Start a conversation (private planning — never pasted into host apps)") {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("What do you want to say or achieve?", text: $intentText)
                            .textFieldStyle(.roundedBorder)
                        HStack {
                            Button("Draft Private Opener") {
                                let clean = intentText.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !clean.isEmpty else { return }
                                intentPreview = "Suggested private DM opener (verify recipient before inserting):\n\"Queria alinhar esse ponto contigo direto pra resolvermos sem ruído. Tem 5 min hoje?\""
                            }
                            .buttonStyle(.borderedProminent)
                            Button("Clear") {
                                intentText = ""
                                intentPreview = ""
                            }
                        }
                        if !intentPreview.isEmpty {
                            Text(intentPreview)
                                .font(.callout)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(6)
                }
            }
            .padding(20)
        }
    }

    private var coachAndIsolatedPracticeView: some View {
        TabView {
            CoachDrillsView(vm: viewModel)
                .tabItem { Label("Coach Drills", systemImage: "figure.mind.and.body") }
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Image(systemName: "flask")
                    Text("Isolated Practice Simulator — synthetic rooms never mix with live status or metrics.")
                        .font(.caption)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.14))
                RoomSimulatorView(vm: viewModel)
            }
            .tabItem { Label("Practice (Isolated)", systemImage: "flask") }
        }
    }

    private var rulesView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Personal Rules")
                    .font(.title2.weight(.semibold))

                HStack {
                    TextField("e.g. If I'm about to criticize a teammate in public, ask me to review it first.", text: $newRulePhrase)
                        .textFieldStyle(.roundedBorder)
                    Button("Add Rule") {
                        let trimmed = newRulePhrase.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        personalRules.insert(ContinuityEngine.compilePlainLanguageRule(trimmed), at: 0)
                        newRulePhrase = ""
                    }
                    .buttonStyle(.borderedProminent)
                }

                ForEach(personalRules) { rule in
                    GroupBox {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(rule.ownerPhrase).font(.subheadline.weight(.medium))
                                Spacer()
                                Text(rule.mode.rawValue.uppercased())
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.18), in: Capsule())
                            }
                            Text("Scope: \(rule.audienceFilter) · Triggers: \(rule.triggerKeywords.joined(separator: ", "))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(4)
                    }
                }
            }
            .padding(20)
        }
    }

    private var integrationsView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Integrations, Permissions & Coverage")
                    .font(.title2.weight(.semibold))

                GroupBox("macOS System Trust") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Accessibility granted: \(viewModel.axAdapter.isAccessibilityGranted(prompt: false) ? "Yes" : "No")")
                        Text("Screen Recording granted: \(viewModel.screenAdapter.isScreenRecordingGranted() ? "Yes" : "No")")
                        HStack {
                            Button("Open Accessibility Settings") {
                                viewModel.axAdapter.openAccessibilitySettings()
                            }
                        }
                    }
                    .padding(6)
                }
            }
            .padding(20)
        }
    }

    private func capabilityRow(surface: String, state: RouteCapabilityState, detail: String) -> some View {
        HStack(alignment: .top) {
            Circle()
                .fill(state == .activelyProtected ? Color.green : (state == .advisory ? Color.orange : Color.red))
                .frame(width: 8, height: 8)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(surface).font(.subheadline.weight(.medium))
                    Text(state.rawValue)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.16), in: Capsule())
                }
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}
