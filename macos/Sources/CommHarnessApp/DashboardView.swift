import CommHarnessCore
import SwiftUI

public enum DashboardDestination: String, CaseIterable, Identifiable {
    case today = "Today"
    case conversations = "Conversations"
    case memory = "Memory"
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
        case .memory: return "books.vertical"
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

    @State private var changingPrivacy = false
    private var discreet: Bool { viewModel.config.stealthMode }
    private var privateContent: Bool { selected != .today && selected != .integrations }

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
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: discreet ? "eye.slash.fill" : "eye")
                    Text(discreet ? "Stealth" : "Standard").font(.headline)
                    Text(discreet ? "Private details hidden" : "Details visible").foregroundStyle(.secondary)
                    Spacer()
                    Text("⇧⌘H").font(.caption.monospaced()).foregroundStyle(.secondary)
                    Toggle("Stealth", isOn: Binding(get: { discreet }, set: { enabled in
                        changingPrivacy = true
                        if enabled { viewModel.config.stealthMode = true }
                        Task {
                            await viewModel.engine.setStealthMode(enabled)
                            viewModel.config.stealthMode = await viewModel.engine.runtimeState().stealthMode
                            changingPrivacy = false
                        }
                    })).toggleStyle(.switch).labelsHidden().disabled(changingPrivacy)
                    Divider().frame(height: 18)
                    Button { Task { await viewModel.refresh() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }.buttonStyle(.borderless).help("Refresh status and activity")
                }.padding(.horizontal,24).padding(.vertical,14).background(.bar)
                Divider()
                if discreet && privateContent {
                    ContentUnavailableView("Details hidden", systemImage: "eye.slash",
                        description: Text("Turn off Stealth to open this section. Your send checks stay on when you change modes."))
                } else {
                switch selected {
                case .today:
                    todayView
                case .conversations:
                    conversationsView
                case .memory:
                    HistoryPanel()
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
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 880, minHeight: 580)
    }

    private var todayView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Today").font(.system(size: 28, weight: .bold, design: .rounded))
                    Spacer()
                    Text(Date.now, format: .dateTime.weekday(.wide).month().day()).foregroundStyle(.secondary)
                }
                HStack(alignment: .center, spacing: 18) {
                    Image(systemName: discreet ? "eye.slash" : "shield.lefthalf.filled")
                        .font(.system(size: 28, weight: .medium))
                        .frame(width: 64, height: 64).background(.white.opacity(0.1), in: Circle())
                    VStack(alignment: .leading, spacing: 6) {
                        Text(viewModel.keyGateAvailable ? "Input monitor running" : "Input monitor unavailable")
                            .font(.title2.weight(.semibold))
                        Text(discreet ? "Names, messages and activity are hidden. Your chat app is still visible." : "Names, messages and recent activity can appear on this screen.")
                            .foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }.foregroundStyle(.white).padding(22)
                    .background(LinearGradient(colors: [Color(red:0.09,green:0.12,blue:0.18),Color(red:0.14,green:0.25,blue:0.29)],startPoint:.topLeading,endPoint:.bottomTrailing), in: RoundedRectangle(cornerRadius:18))
                HStack(spacing:12) {
                    check("Accessibility", "hand.raised", viewModel.accessibilityGranted ? "Granted" : "Needs access")
                    check("Input monitor", "keyboard", viewModel.keyGateAvailable ? "Running" : "Unavailable")
                    check("Composer", "text.cursor", viewModel.composerFocused ? "Detected" : "No focus")
                }
                VStack(alignment: .leading, spacing: 13) {
                    HStack {
                        Text("Send coverage").font(.headline)
                        Spacer()
                        Button("Check integrations") { selected = .integrations }.buttonStyle(.link)
                    }
                    capabilityRow(surface:"Slack Desktop", state:viewModel.keyGateAvailable ? .advisory : .unavailable,
                        detail:"Return, Send button and replacement need separate verification.")
                    Divider()
                    capabilityRow(surface:"Browser extension", state:.advisory, detail:"Check the extension in each tab. No live status here.")
                    Divider()
                    capabilityRow(surface:"Android", state:.advisory, detail:"The keyboard cannot block every app’s Send button.")
                }.padding(18).background(.background, in: RoundedRectangle(cornerRadius:16))
                if !discreet {
                if let totals = viewModel.telemetry {
                    Text("Recorded activity").font(.headline)
                    HStack(spacing:12) {
                        check("Rewrites used", "pencil", String(totals.rewritesAccepted))
                        check("Waits", "clock", String(totals.waitsChosen))
                        check("Overrides", "arrow.forward", String(totals.overrides))
                    }
                }
                GroupBox("What needs my attention?") {
                    if !viewModel.openLoops.contains(where: { $0.status != .solved }) {
                        Text("No unresolved items.")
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

                if let snapshot = viewModel.activeSnapshot {
                    let questions = snapshot.recentRows.filter { $0.text.contains("?") || $0.text.localizedCaseInsensitiveContains("please review") }
                    GroupBox("Last visible context · " + snapshot.toConversationRef().title) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Partial screen context · authors and answers unverified").foregroundStyle(.secondary)
                            ForEach(questions.indices, id: \.self) { i in
                                Text(questions[i].text).textSelection(.enabled)
                            }
                            if ContinuityEngine.classifyCommitmentCandidate(text: snapshot.draftText) == .commitment {
                                let count = viewModel.openLoops.filter { $0.status != .solved }.count
                                Label("Possible commitment · \(count) open items across your lists. Check scope and availability first.", systemImage: "calendar.badge.exclamationmark")
                                    .foregroundStyle(.orange)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                    }
                }
            }
            }
            .padding(24)
        }.background(Color(nsColor:.windowBackgroundColor))
    }

    private func check(_ name: String, _ symbol: String, _ value: String) -> some View {
        VStack(alignment:.leading, spacing:8) {
            Label(name, systemImage:symbol).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.system(size:16, weight:.semibold, design:.rounded)).monospacedDigit()
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading)
            .background(.background,in:RoundedRectangle(cornerRadius:14))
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
                                let intent = clean.folding(options: .diacriticInsensitive, locale: .current).lowercased()
                                let openers = [
                                    ("cobrar|retomar|acompanhar", "Conseguiu avançar nisso? Tem algo travando?"),
                                    ("limite|recusar", "Entendi o pedido. Não consigo assumir isso agora."),
                                    ("desculp|reparar", "Falei de um jeito atravessado, foi mal. Podemos retomar?"),
                                    ("discord|conflito", "Vejo isso de outro jeito. Podemos comparar as opções?"),
                                    ("prazo|negocia", "Antes de fechar a data, preciso revisar o escopo."),
                                    ("feedback", "Queria conversar em particular sobre o que aconteceu. Como você viu a situação?"),
                                    ("ajuda", "Consegue me ajudar a destravar uma coisa?"),
                                    ("follow up|check in", "Any progress on this? Anything blocking you?"),
                                    ("disagree|push back", "I see it differently. Can we compare the trade-offs?")
                                ]
                                intentPreview = openers.first { intent.range(of: $0.0, options: .regularExpression) != nil }?.1 ?? "Queria conversar sobre isso. Tem um momento?"
                            }
                            .buttonStyle(.borderedProminent)
                            Button("Clear") {
                                intentText = ""
                                intentPreview = ""
                            }
                        }
                        if !intentPreview.isEmpty {
                            Text(intentPreview).textSelection(.enabled)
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

                GroupBox("Live checks") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(viewModel.keyGateAvailable ? "Keyboard monitor running" : "Keyboard monitor unavailable")
                        Text(viewModel.composerFocused ? "Focused editor detected" : "No supported editor in focus")
                        Text("Return, click and replacement need separate live tests. Browser and Android coverage is unverified here.")
                    }.padding(8)
                }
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
