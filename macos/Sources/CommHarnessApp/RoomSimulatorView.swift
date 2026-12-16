import AppKit
import CommHarnessCore
import SwiftUI

public struct SimulatedTurn: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public var who: String // "them" or "me"
    public var text: String

    public init(who: String, text: String) {
        self.who = who
        self.text = text
    }
}

public struct RoomScenarioPreset: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let domain: Domain
    public let platform: ChatPlatform
    public let roomTitle: String
    public let turns: [SimulatedTurn]
    public let draft: String
    public let instructions: String

    public static let presets: [RoomScenarioPreset] = [
        RoomScenarioPreset(
            id: "client-eod",
            name: "Client pushing for EOD commit",
            domain: .workClient,
            platform: .slack,
            roomTitle: "#client-delivery",
            turns: [
                SimulatedTurn(who: "them", text: "Hey, we need an answer now — can you commit to shipping the extra checkout flow before EOD tomorrow?"),
            ],
            draft: "Look, that wasn't in scope at all, fine I'll just pull an all-nighter and get it done!!",
            instructions: "Flag if I'm making a rushed commitment under pressure or getting defensive. Remind me waiting is an option."
        ),
        RoomScenarioPreset(
            id: "calm-teammate",
            name: "Calm teammate after bug",
            domain: .workInternal,
            platform: .slack,
            roomTitle: "#eng-backend",
            turns: [
                SimulatedTurn(who: "them", text: "Hey, noticed staging returned 500 after the migration. Any idea if it's the env var or schema?"),
            ],
            draft: "I ALREADY tested that locally!! People keep blaming my PR without even reading the logs.",
            instructions: "Catch when the other side is calm and I'm escalating. Keep my direct style, drop the heat."
        ),
        RoomScenarioPreset(
            id: "heated-community",
            name: "Heated Telegram / Community group",
            domain: .techCommunity,
            platform: .telegram,
            roomTitle: "Builders Group",
            turns: [
                SimulatedTurn(who: "them", text: "Honestly your take here is pretty out of line, please stop dismissing everyone's points."),
            ],
            draft: "That's ridiculous, people just can't handle the truth and want a safe space instead of facts!",
            instructions: "In public groups, screenshots live forever. Watch for defensive slogans, escalation, and remind me I don't have to reply."
        ),
        RoomScenarioPreset(
            id: "friday-scope",
            name: "PT · Sexta escopo",
            domain: .workClient,
            platform: .telegram,
            roomTitle: "Founder DM",
            turns: [
                SimulatedTurn(who: "them", text: "Consegue me confirmar agora o valor pra incluir o módulo extra segunda?"),
            ],
            draft: "Fechado, eu garanto que entrego tudo segunda de manhã pelo mesmo preço!",
            instructions: "Nunca fechar escopo ou preço no impulso. Me oferece uma resposta curta e natural pra ganhar tempo."
        ),
        RoomScenarioPreset(
            id: "es-partner-urgent",
            name: "ES · Socio urgente",
            domain: .workClient,
            platform: .telegram,
            roomTitle: "Mateo Ruiz",
            turns: [
                SimulatedTurn(who: "them", text: "Necesito saber ahora, sí o no — ¿cerramos hoy con ese presupuesto?"),
            ],
            draft: "Trato hecho, te lo garantizo hoy mismo sin revisar los números!!",
            instructions: "En español, si me presionan para confirmar presupuesto hoy, recuérdame ganar tiempo con una respuesta corta y natural."
        )
    ]
}

public struct RoomSimulatorView: View {
    @ObservedObject var vm: AppViewModel

    @State private var roomTitle: String = "#client-delivery"
    @State private var platform: ChatPlatform = .slack
    @State private var domain: Domain = .workClient
    @State private var turns: [SimulatedTurn] = RoomScenarioPreset.presets[0].turns
    @State private var draft: String = RoomScenarioPreset.presets[0].draft
    @State private var customInstructions: String = RoomScenarioPreset.presets[0].instructions

    @State private var newTurnWho: String = "them"
    @State private var newTurnText: String = ""
    @State private var simulatedBurstCount: Int = 0
    @State private var simulateQuietHours: Bool = false

    @State private var decision: EvaluationDecision?
    @State private var rewrite: RewriteResult?
    @State private var advice: LLMDecisionAdvice?
    @State private var isBusy: Bool = false

    @State private var availableWindows: [CapturableWindowInfo] = []
    @State private var selectedWindowID: CGWindowID = 0
    @State private var ocrSummary: String?
    @State private var showNormalPreview: Bool = false

    public init(vm: AppViewModel) {
        self.vm = vm
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Live Screen Vision OCR Bar
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "eye")
                            .foregroundStyle(.secondary)
                        Text("Live Screen Reader (On-Device Vision OCR · ⌘⇧R)")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Button("Open Mock Chat") {
                            openMockChatSimulator()
                        }
                        .controlSize(.small)
                        Button("Refresh Windows") {
                            Task { await loadWindows() }
                        }
                        .controlSize(.small)
                        Button("Read Screen Now") {
                            Task { await captureScreenIntoSimulator() }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    HStack(spacing: 8) {
                        Picker("Target Window", selection: $selectedWindowID) {
                            Text("Auto (frontmost chat / browser)").tag(CGWindowID(0))
                            ForEach(availableWindows) { win in
                                Text("\(win.appName) — \(win.title)").tag(win.id)
                            }
                        }
                        .controlSize(.small)

                        if !vm.screenAdapter.isScreenRecordingGranted() {
                            Button("Grant Screen Recording") {
                                _ = vm.screenAdapter.requestScreenRecordingPermission()
                                vm.screenAdapter.openScreenRecordingSettings()
                            }
                            .controlSize(.small)
                        }
                    }

                    if let ocrSummary {
                        Text(ocrSummary)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    if let lastOCR = vm.lastScreenOCR {
                        OCRLayoutDebugView(layout: lastOCR.layout)
                    }
                }
                .padding(10)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))

                // Scenario Presets
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Text("Scenarios:").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                        ForEach(RoomScenarioPreset.presets) { preset in
                            Button(preset.name) { loadPreset(preset) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }

                // Room metadata
                HStack(spacing: 10) {
                    Picker("Platform", selection: $platform) {
                        Text("Slack").tag(ChatPlatform.slack)
                        Text("Telegram").tag(ChatPlatform.telegram)
                        Text("WhatsApp").tag(ChatPlatform.whatsapp)
                        Text("Discord").tag(ChatPlatform.discord)
                    }
                    .frame(width: 145)
                    .controlSize(.small)

                    Picker("Room", selection: $domain) {
                        ForEach([Domain.workClient, .workInternal, .recruitingExec, .techCommunity, .closeFriend, .family, .unknown], id: \.self) { d in
                            Text(d.displayLabel).tag(d)
                        }
                    }
                    .frame(width: 165)
                    .controlSize(.small)

                    TextField("Room title", text: $roomTitle)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)

                    Toggle("Off-hours", isOn: $simulateQuietHours)
                        .controlSize(.small)
                }

                // Multi-turn simulated conversation thread
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Room Context (recent messages — edit or pull from screen)").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Clear") { turns.removeAll() }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                    }

                    if turns.isEmpty {
                        Text("No prior messages. Add turns below or click 'Read Screen Now'.")
                            .font(.system(size: 11)).foregroundStyle(.tertiary)
                    } else {
                        ForEach(turns) { turn in
                            HStack(alignment: .top, spacing: 6) {
                                Text(turn.who == "me" ? "ME" : "THEM")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background((turn.who == "me" ? Color.blue : Color.secondary).opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
                                Text(turn.text)
                                    .font(.system(size: 11.5))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Button("✕") {
                                    turns.removeAll { $0.id == turn.id }
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    HStack(spacing: 6) {
                        Picker("", selection: $newTurnWho) {
                            Text("Them").tag("them")
                            Text("Me").tag("me")
                        }
                        .labelsHidden()
                        .frame(width: 78)
                        .controlSize(.small)

                        TextField("Add a message to the room…", text: $newTurnText)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .onSubmit { appendTurn() }

                        Button("Add") { appendTurn() }.controlSize(.small)
                    }
                }
                .padding(10)
                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))

                // Custom Room-Reading Instructions
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Your Room-Reading Instructions (teach the harness how to read this room for you)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Save as Second Brain Rule") {
                            Task { await saveInstructionsAsMemory() }
                        }
                        .controlSize(.small)
                    }
                    TextEditor(text: $customInstructions)
                        .font(.system(size: 12))
                        .frame(height: 54)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.14)))
                }

                // Simulated Draft
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Your Simulated Draft").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        Spacer()
                        Text("Burst counter: \(simulatedBurstCount)").font(.system(size: 10.5)).foregroundStyle(.secondary)
                        Button("+1 Rapid Send") {
                            Task { await simulatePriorSend() }
                        }
                        .controlSize(.mini)
                    }
                    TextEditor(text: $draft)
                        .font(.system(size: 12.5))
                        .frame(height: 76)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.16)))
                }

                // Simulation action buttons
                HStack(spacing: 8) {
                    Button("Simulate Room Read") { Task { await runSimulation(rewriteMode: nil) } }
                        .buttonStyle(.borderedProminent)
                    Button("Simulate Human Rewrite") { Task { await runSimulation(rewriteMode: "minimal_edit") } }
                        .buttonStyle(.bordered)
                    Button("Simulate Buy Time") { Task { await runSimulation(rewriteMode: "buy_time") } }
                        .buttonStyle(.bordered)
                    Button("Act vs. Wait?") { Task { await runDecisionSimulation() } }
                        .buttonStyle(.bordered)
                    Spacer()
                    if isBusy { ProgressView().scaleEffect(0.65) }
                }

                // Live Results + Office Stealth vs Normal Chip Preview
                if let dec = decision {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Simulation Result")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer()
                            Toggle("Preview Normal (Non-Stealth)", isOn: $showNormalPreview)
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                        }

                        // Exact live preview of what appears on screen
                        HStack(spacing: 10) {
                            Text("On-screen chip:")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            let previewPres = StealthCopy.buildPresentation(
                                verdict: dec.verdict,
                                severity: dec.severity,
                                action: dec.action,
                                findings: dec.reasons,
                                audience: dec.audience,
                                stealthMode: !showNormalPreview
                            )
                            StealthChipView(presentation: previewPres, onTap: {})
                            Spacer()
                            Text("Verdict: \(dec.verdict.rawValue) · \(dec.severity.rawValue) · \(dec.action.rawValue)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }

                        HStack(spacing: 14) {
                            Text("Room heat: \(dec.roomHeat.rawValue)").font(.system(size: 11))
                            Text("Risk: \(dec.audience.riskTier.rawValue)").font(.system(size: 11))
                            Text("LLM used: \(dec.evaluatedByLLM ? "yes" : "Tier 0 only")").font(.system(size: 11))
                        }
                        .foregroundStyle(.secondary)

                        if !dec.reasons.isEmpty {
                            Text("Signals: " + dec.reasons.map { $0.code.rawValue }.joined(separator: ", "))
                                .font(.system(size: 11, design: .monospaced))
                        }

                        if !dec.recalledMemories.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Second Brain Recalled:").font(.system(size: 11, weight: .medium))
                                ForEach(dec.recalledMemories.prefix(3), id: \.id) { mem in
                                    Text("• [\(mem.sourceType)] \(mem.title): \(mem.excerpt)")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        if let rw = rewrite {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Rewrite (\(rw.mode) · \(rw.providerId))")
                                        .font(.system(size: 11, weight: .semibold))
                                    Spacer()
                                    Button("Copy") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(rw.rewritten, forType: .string)
                                        vm.statusBanner = "Copied simulated rewrite."
                                    }
                                    .controlSize(.mini)
                                }
                                Text(rw.rewritten)
                                    .font(.system(size: 12.5))
                                    .textSelection(.enabled)
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                                if !rw.passedInvariants {
                                    Text("Anti-robotic validator flagged: \(rw.rejectedReasons.joined(separator: ", "))")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.orange)
                                }
                            }
                        }

                        if let adv = advice {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Decision Advice: \(adv.recommendedChoice.rawValue.uppercased()) — \(adv.shortReason)")
                                    .font(.system(size: 12, weight: .semibold))
                                Text("Buy-time option: \"\(adv.waitReplyDraft)\"")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .task { await loadWindows() }
        .onChange(of: vm.lastScreenOCR?.rawText) { _, _ in
            if let ocr = vm.lastScreenOCR {
                applyOCRResult(ocr)
            }
        }
    }

    private func loadPreset(_ preset: RoomScenarioPreset) {
        roomTitle = preset.roomTitle
        platform = preset.platform
        domain = preset.domain
        turns = preset.turns
        draft = preset.draft
        customInstructions = preset.instructions
        simulatedBurstCount = 0
        decision = nil
        rewrite = nil
        advice = nil
    }

    private func appendTurn() {
        let trimmed = newTurnText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        turns.append(SimulatedTurn(who: newTurnWho, text: trimmed))
        newTurnText = ""
    }

    private func loadWindows() async {
        availableWindows = await vm.screenAdapter.listCapturableWindows()
    }

    private func captureScreenIntoSimulator() async {
        isBusy = true
        defer { isBusy = false }
        do {
            let wid: CGWindowID? = selectedWindowID == 0 ? nil : selectedWindowID
            let profiles = await vm.engine.listProfiles()
            let res = try await vm.screenAdapter.captureAndReadWindow(windowID: wid, knownProfiles: profiles)
            vm.lastScreenOCR = res
            applyOCRResult(res)
            await runSimulation(rewriteMode: nil)
        } catch {
            ocrSummary = error.localizedDescription
            vm.statusBanner = error.localizedDescription
        }
    }

    private func openMockChatSimulator() {
        let candidates = [
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("simulator/mock-chat.html"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("../simulator/mock-chat.html"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Projects/comm-harness/simulator/mock-chat.html")
        ]
        if let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            NSWorkspace.shared.open(url)
            vm.statusBanner = "Opened Mock Chat Simulator in browser. Press ⌘⇧R or 'Read Screen Now' to test Vision OCR."
        } else {
            vm.statusBanner = "Could not locate simulator/mock-chat.html"
        }
    }

    private func applyOCRResult(_ res: ScreenOCRResult) {
        roomTitle = res.layout.detectedRoomTitle
        if res.platform != .other { platform = res.platform }
        turns = res.messages.map { SimulatedTurn(who: $0.who, text: ($0.sender.map { "\($0): " } ?? "") + $0.text) }
        if !res.draftText.isEmpty {
            draft = res.draftText
        }
        if let firstMatched = res.layout.matchedPeople.first {
            domain = firstMatched.domain
        }
        let matchedStr = res.layout.matchedPeople.isEmpty
            ? ""
            : " · Matched People: \(res.layout.matchedPeople.map(\.displayName).joined(separator: ", "))"
        ocrSummary = "Vision OCR (\(res.appName) · \(res.ocrLatencyMs) ms): \(res.messages.count) msgs, \(res.layout.ignoredSidebarCount) sidebar items ignored\(matchedStr)."
    }

    private func makeConvRef() -> ConversationRef {
        ConversationRef(
            platform: platform,
            workspace: "simulator",
            conversationId: "sim-\(roomTitle.lowercased())",
            title: roomTitle,
            kind: roomTitle.hasPrefix("#") || roomTitle.lowercased().contains("group") ? .group : .dm,
            keyStrength: .native
        )
    }

    private func simulatePriorSend() async {
        let conv = makeConvRef()
        await vm.engine.recordMessageSent(conversation: conv, outcomeKind: "clean_send")
        simulatedBurstCount += 1
        await runSimulation(rewriteMode: nil)
    }

    private func runSimulation(rewriteMode: String?) async {
        isBusy = true
        defer { isBusy = false }
        let conv = makeConvRef()
        if let digit = domain.shortcutDigit {
            _ = try? await vm.engine.labelConversation(conversation: conv, digit: digit)
        }
        let windowMsgs = turns.map { WindowMessage(who: $0.who, text: $0.text) }
        let timeISO = simulateQuietHours ? "2026-12-13T23:30:00Z" : "2026-12-15T15:00:00Z"
        let req = EvaluateRequest(
            conversation: conv,
            draft: draft,
            window: windowMsgs,
            isSendIntent: true,
            useLLM: true,
            localTimeISO: timeISO,
            customInstructions: customInstructions
        )
        decision = await vm.engine.evaluate(req)
        if let rewriteMode {
            rewrite = await vm.engine.rewrite(req, mode: rewriteMode)
        }
    }

    private func runDecisionSimulation() async {
        isBusy = true
        defer { isBusy = false }
        let conv = makeConvRef()
        if let digit = domain.shortcutDigit {
            _ = try? await vm.engine.labelConversation(conversation: conv, digit: digit)
        }
        let situation = turns.map { "\($0.who): \($0.text)" }.joined(separator: "\n")
        advice = await vm.engine.adviseDecision(
            conversation: conv,
            situation: "\(situation)\n[User instruction: \(customInstructions)]",
            draft: draft
        )
    }

    private func saveInstructionsAsMemory() async {
        let trimmed = customInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let mem = MemoryItem(
            kind: .rule,
            title: "Room reading rule (\(domain.displayLabel))",
            content: trimmed,
            tags: ["room-reading", domain.rawValue, platform.rawValue],
            domain: domain,
            importance: 5
        )
        _ = try? await vm.engine.addMemory(mem)
        await vm.refresh()
        vm.statusBanner = "Saved room-reading instruction to portable Second Brain vault."
    }
}

/// Visual miniature bounding-box inspector showing exactly how Spatial Vision OCR segmented the screen.
struct OCRLayoutDebugView: View {
    let layout: ParsedScreenLayout

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                legendDot(.green, "Header")
                legendDot(.gray, "Sidebar ignored (\(layout.ignoredSidebarCount))")
                legendDot(.blue, "Them")
                legendDot(.purple, "Me")
                legendDot(.orange, "Draft")
                Spacer()
                if !layout.matchedPeople.isEmpty {
                    Text("Org Match: \(layout.matchedPeople.map(\.displayName).joined(separator: ", "))")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.orange)
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.black.opacity(0.18))
                    ForEach(layout.debugRegions.prefix(60)) { reg in
                        let rect = CGRect(
                            x: reg.box.x * geo.size.width,
                            y: (1.0 - reg.box.y - reg.box.height) * geo.size.height,
                            width: max(4, reg.box.width * geo.size.width),
                            height: max(4, reg.box.height * geo.size.height)
                        )
                        Rectangle()
                            .fill(color(for: reg.zone).opacity(0.28))
                            .overlay(Rectangle().stroke(color(for: reg.zone).opacity(0.8), lineWidth: 0.7))
                            .frame(width: rect.width, height: rect.height)
                            .offset(x: rect.origin.x, y: rect.origin.y)
                    }
                }
            }
            .frame(height: 110)
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }

    private func color(for zone: OCRZoneKind) -> Color {
        switch zone {
        case .header: return .green
        case .sidebar: return .gray
        case .them: return .blue
        case .me: return .purple
        case .draft: return .orange
        case .ignored: return .secondary
        }
    }
}
