import AppKit
import CommHarnessCore
import SwiftUI

@MainActor
public final class AppViewModel: ObservableObject {
    public let engine: HarnessEngine
    public let axAdapter: SlackAXAdapter
    public let screenAdapter: ScreenVisionAdapter

    @Published public var selectedTab: Int = 0
    @Published public var config: AppConfig = AppConfig()
    @Published public var state: HarnessRuntimeState?
    @Published public var memories: [MemoryItem] = []
    @Published public var decisions: [DecisionRecord] = []
    @Published public var openLoops: [OpenLoopItem] = []
    @Published public var profiles: [AudienceProfile] = []
    @Published public var telemetry: TelemetrySummary?
    @Published public var voiceMarkdown: String = ""
    @Published public var accessibilityGranted: Bool = false
    @Published public var screenRecordingGranted: Bool = false
    @Published public var lastScreenOCR: ScreenOCRResult?
    @Published var keyGateAvailable = false
    @Published var composerFocused = false
    @Published public var activeSnapshot: AXSnapshot?
    @Published public var activeDecision: EvaluationDecision?
    @Published public var activeBrief: ProactiveRoomBrief?

    // Scratchpad & Decision Helper state
    @Published public var selectedDomain: Domain = .workClient
    @Published public var scratchSituation: String = ""
    @Published public var scratchDraft: String = ""
    @Published public var scratchDecision: EvaluationDecision?
    @Published public var scratchRewrite: RewriteResult?
    @Published public var scratchAdvice: LLMDecisionAdvice?
    @Published public var isBusy: Bool = false
    @Published public var statusBanner: String?

    // Second Brain search & new item inputs
    @Published public var ragQuery: String = ""
    @Published public var ragResults: [RetrievedMemory] = []
    @Published public var newMemoryTitle: String = ""
    @Published public var newMemoryContent: String = ""
    @Published public var newMemoryKind: MemoryKind = .person
    @Published public var newMemoryTags: String = ""

    // Open Loops (Work / Personal / Love — Left To Do vs Solved)
    @Published public var loopFilterArea: String = "all"
    @Published public var newLoopArea: LifeArea = .work
    @Published public var newLoopPerson: String = ""
    @Published public var newLoopTitle: String = ""
    @Published public var newLoopDetails: String = ""

    public init(engine: HarnessEngine, axAdapter: SlackAXAdapter, screenAdapter: ScreenVisionAdapter = ScreenVisionAdapter()) {
        self.engine = engine
        self.axAdapter = axAdapter
        self.screenAdapter = screenAdapter
    }

    public func refresh() async {
        self.config = await engine.currentConfig()
        self.state = await engine.runtimeState()
        self.memories = await engine.listMemories()
        self.decisions = await engine.listDecisions()
        self.openLoops = await engine.listOpenLoops()
        self.profiles = await engine.listProfiles()
        self.telemetry = await engine.telemetrySummary()
        self.voiceMarkdown = await engine.loadVoiceMarkdown()
        self.accessibilityGranted = axAdapter.isAccessibilityGranted(prompt: false)
        self.screenRecordingGranted = screenAdapter.isScreenRecordingGranted()
    }

    public func readLiveRoom() async {
        isBusy = true
        defer { isBusy = false }
        do {
            let profiles = await engine.listProfiles()
            lastScreenOCR = try await screenAdapter.captureAndReadWindow(windowID: nil, knownProfiles: profiles)
            statusBanner = "Read \(lastScreenOCR?.messages.count ?? 0) messages from \(lastScreenOCR?.layout.detectedRoomTitle ?? "active chat")."
            await refresh()
        } catch {
            statusBanner = error.localizedDescription
            await refresh()
        }
    }

    /// Pulls the conversation that is already focused in Slack/Discord.
    /// This is the primary CGuard workflow; the window is only a companion to the chat app.
    public func refreshActiveContext() async {
        accessibilityGranted = axAdapter.isAccessibilityGranted()
        guard accessibilityGranted else {
            statusBanner = "Allow CGuard in System Settings → Privacy & Security → Accessibility, then try again."
            return
        }
        guard let snapshot = axAdapter.captureFocusedSnapshot() else {
            if activeSnapshot != nil { return }
            statusBanner = "Open a supported chat app and focus the conversation. CGuard follows the frontmost room."
            return
        }

        isBusy = true
        defer { isBusy = false }
        activeSnapshot = snapshot
        let conversation = snapshot.toConversationRef()
        let draft = snapshot.draftText.trimmingCharacters(in: .whitespacesAndNewlines)

        if !snapshot.recentRows.isEmpty {
            activeBrief = await engine.briefRoomBeforeDraft(conversation: conversation, window: snapshot.recentRows)
        } else {
            activeBrief = nil
        }

        if !draft.isEmpty {
            activeDecision = await engine.evaluate(EvaluateRequest(
                conversation: conversation,
                draft: draft,
                window: snapshot.recentRows,
                isSendIntent: false,
                useLLM: draft.count >= 20
            ))
        } else {
            activeDecision = nil
        }
        statusBanner = nil
    }

    public func rewriteActiveDraft(mode: String) async {
        guard let snapshot = activeSnapshot,
              !snapshot.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        isBusy = true
        defer { isBusy = false }
        let result = await engine.rewrite(
            EvaluateRequest(conversation: snapshot.toConversationRef(), draft: snapshot.draftText, window: snapshot.recentRows),
            mode: mode
        )
        guard axAdapter.replaceFocusedDraft(with: result.rewritten) else {
            statusBanner = "Could not update the composer. The suggested draft is available in the intervention panel."
            return
        }
        statusBanner = "Draft updated in (snapshot.toConversationRef().title). Nothing was sent."
        await refreshActiveContext()
    }

    public func parkActiveDraft() async {
        guard let snapshot = activeSnapshot,
              !snapshot.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let conversation = snapshot.toConversationRef()
        await engine.parkDraft(entityKey: conversation.entityKey, title: conversation.title, text: snapshot.draftText, minutes: 30)
        statusBanner = "Draft parked for 30 minutes. It remains unsent."
    }

    public func saveSettings() async {
        do {
            try await engine.updateConfig(config)
            try await engine.saveVoiceMarkdown(voiceMarkdown)
            await refresh()
            statusBanner = "Saved."
        } catch {
            statusBanner = "Save failed: \(error.localizedDescription)"
        }
    }

    public func runScratchpadCheck(mode: String? = nil) async {
        guard !scratchDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        isBusy = true
        defer { isBusy = false }

        let conv = ConversationRef(
            platform: .slack,
            workspace: "scratchpad",
            conversationId: "scratch-\(selectedDomain.rawValue)",
            title: selectedDomain.displayLabel,
            kind: .dm
        )
        let window: [WindowMessage] = scratchSituation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? []
            : [WindowMessage(who: "them", text: scratchSituation)]

        let req = EvaluateRequest(
            conversation: conv,
            draft: scratchDraft,
            window: window,
            isSendIntent: true,
            useLLM: true
        )
        // Temporarily ensure selected domain profile is set for scratchpad room
        _ = try? await engine.labelConversation(conversation: conv, digit: selectedDomain.shortcutDigit ?? 1)
        let eval = await engine.evaluate(req)
        self.scratchDecision = eval

        if let mode {
            self.scratchRewrite = await engine.rewrite(req, mode: mode)
        }
    }

    public func askSecondBrainDecision() async {
        let context = scratchSituation.isEmpty ? scratchDraft : scratchSituation
        guard !context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        isBusy = true
        defer { isBusy = false }

        let conv = ConversationRef(
            platform: .slack,
            workspace: "scratchpad",
            conversationId: "scratch-\(selectedDomain.rawValue)",
            title: selectedDomain.displayLabel,
            kind: .dm
        )
        _ = try? await engine.labelConversation(conversation: conv, digit: selectedDomain.shortcutDigit ?? 1)
        self.scratchAdvice = await engine.adviseDecision(conversation: conv, situation: context, draft: scratchDraft)
    }

    public func logDecisionChoice(_ choice: DecisionActionChoice, waitMinutes: Int? = nil) async {
        let title = String((scratchSituation.isEmpty ? scratchDraft : scratchSituation).prefix(64))
        let waitDate = waitMinutes.map { Date().addingTimeInterval(TimeInterval($0 * 60)) }
        let rec = DecisionRecord(
            title: title.isEmpty ? "Untitled decision" : title,
            situation: scratchSituation.isEmpty ? scratchDraft : scratchSituation,
            domain: selectedDomain,
            choice: choice,
            status: choice == .actNow ? .acted : (choice == .wait ? .waiting : .declined),
            reasoning: scratchAdvice?.shortReason ?? "Logged from Scratchpad",
            waitUntil: waitDate,
            tags: [selectedDomain.rawValue]
        )
        _ = try? await engine.saveDecision(rec)
        await refresh()
        statusBanner = choice == .wait ? "Logged as waiting — no need to reply right now." : "Decision logged to portable vault."
    }

    public func addNewMemory() async {
        guard !newMemoryTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !newMemoryContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let tags = newMemoryTags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let item = MemoryItem(
            kind: newMemoryKind,
            title: newMemoryTitle,
            content: newMemoryContent,
            tags: tags,
            domain: selectedDomain,
            importance: 4
        )
        _ = try? await engine.addMemory(item)
        newMemoryTitle = ""
        newMemoryContent = ""
        newMemoryTags = ""
        await refresh()
        statusBanner = "Memory saved to portable vault."
    }

    public func saveMappedPerson(profile: AudienceProfile, roleLabel: String, teamLabel: String) async {
        do {
            try await engine.upsertAudienceProfile(profile)
            let memBody = [
                "Role: \(roleLabel)\(teamLabel.isEmpty ? "" : " (\(teamLabel))")",
                profile.notes.map { "How to communicate: \($0)" },
                profile.ifThenRule.map { "If-then rule: \($0)" },
                profile.frictionTriggers.isEmpty ? nil : "Friction triggers: \(profile.frictionTriggers.joined(separator: ", "))"
            ].compactMap { $0 }.joined(separator: " | ")

            let mem = MemoryItem(
                id: "person-\(profile.key)",
                kind: .person,
                title: "\(profile.displayName) (\(roleLabel))",
                content: memBody,
                tags: ["person", roleLabel.lowercased(), profile.domain.rawValue, profile.powerDynamic.rawValue] + (teamLabel.isEmpty ? [] : [teamLabel.lowercased()]),
                entityKey: profile.key,
                domain: profile.domain,
                importance: profile.powerDynamic == .upward || profile.powerDynamic == .externalHighStakes ? 5 : 4
            )
            _ = try await engine.addMemory(mem)
            await refresh()
            statusBanner = "Mapped \(profile.displayName) (\(roleLabel)) to portable vault."
        } catch {
            statusBanner = "Could not save person: \(error.localizedDescription)"
        }
    }

    public func addNewOpenLoop() async {
        guard !newLoopTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let person = newLoopPerson.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = OpenLoopItem(
            area: newLoopArea,
            personOrRoom: person.isEmpty ? "General" : person,
            title: newLoopTitle.trimmingCharacters(in: .whitespacesAndNewlines),
            details: newLoopDetails.trimmingCharacters(in: .whitespacesAndNewlines),
            status: .open
        )
        _ = try? await engine.saveOpenLoop(item)
        newLoopPerson = ""
        newLoopTitle = ""
        newLoopDetails = ""
        await refresh()
        statusBanner = "Open loop tracked in portable RAG vault."
    }

    public func toggleOpenLoopStatus(_ item: OpenLoopItem, next: OpenLoopStatus) async {
        var updated = item
        updated.status = next
        if next == .solved && updated.resolutionNote == nil {
            updated.resolutionNote = "Marked solved"
        }
        _ = try? await engine.saveOpenLoop(updated)
        await refresh()
    }

    public func runRAGSearch() async {
        guard !ragQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            ragResults = []
            return
        }
        ragResults = await engine.searchSecondBrain(query: ragQuery, limit: 8)
    }

    public func exportVaultToFile() async {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "comm-harness-vault-bundle.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let bundle = await engine.exportPortableVault()
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(bundle) {
            try? data.write(to: url, options: .atomic)
            statusBanner = "Exported portable vault to \(url.lastPathComponent)."
        }
    }

    public func importVaultFromFile() async {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: url),
           let bundle = try? dec.decode(PortableVaultBundle.self, from: data),
           let summary = try? await engine.importPortableVault(bundle) {
            await refresh()
            statusBanner = "Merged +\(summary.memoriesAdded) memories, +\(summary.decisionsAdded) decisions, +\(summary.profilesAdded) profiles."
        } else {
            statusBanner = "Could not import bundle."
        }
    }
}

public struct MainWorkspaceView: View {
    @ObservedObject var vm: AppViewModel

    public init(vm: AppViewModel) {
        self.vm = vm
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "shield.lefthalf.filled")
                    .foregroundStyle(vm.config.stealthMode ? Color.secondary : Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("CGuard").font(.system(size: 13, weight: .semibold))
                    Text(vm.activeSnapshot.map { "Beside \($0.toConversationRef().title)" } ?? "Quietly beside your chat")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button("Practice") { vm.selectedTab = 7 }
                    Button("Draft & Decide") { vm.selectedTab = 3 }
                    Button("People & Teams") { vm.selectedTab = 2 }
                    Button("Second Brain") { vm.selectedTab = 4 }
                    Button("Review") { vm.selectedTab = 6 }
                    Divider()
                    Button("Settings") { vm.selectedTab = 5 }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                Toggle("Office Mode (⌘⇧H)", isOn: Binding(
                    get: { vm.config.stealthMode },
                    set: { val in
                        vm.config.stealthMode = val
                        Task { await vm.saveSettings() }
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            Group {
                switch vm.selectedTab {
                case 1: CoachDrillsView(vm: vm)
                case 2: PeopleMapView(vm: vm)
                case 3: scratchpadTab
                case 4: secondBrainTab
                case 5: settingsTab
                case 6: reviewTab
                case 7: RoomSimulatorView(vm: vm)
                default: LiveGateView(vm: vm)
                }
            }
            .padding(14)

            if let banner = vm.statusBanner {
                HStack {
                    Text(banner).font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Dismiss") { vm.statusBanner = nil }.buttonStyle(.plain).font(.system(size: 11))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.04))
            }
        }
        .frame(minWidth: 640, minHeight: 500)
        .task {
            await vm.refresh()
        }
    }

    private var scratchpadTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Room:").font(.system(size: 12, weight: .medium))
                    Picker("", selection: $vm.selectedDomain) {
                        ForEach([Domain.workClient, .workInternal, .recruitingExec, .techCommunity, .closeFriend, .family], id: \.self) { d in
                            Text(vm.config.stealthMode ? d.stealthLabel : d.displayLabel).tag(d)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                    Spacer()
                    if vm.isBusy { ProgressView().scaleEffect(0.65) }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("What they said / situation (optional — helps read the room & decide)").font(.system(size: 11)).foregroundStyle(.secondary)
                    TextEditor(text: $vm.scratchSituation)
                        .font(.system(size: 12))
                        .frame(height: 62)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Your draft (nothing leaves this box unless you copy/apply it)").font(.system(size: 11)).foregroundStyle(.secondary)
                    TextEditor(text: $vm.scratchDraft)
                        .font(.system(size: 13))
                        .frame(height: 110)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
                }

                HStack(spacing: 8) {
                    Button("Check Room") { Task { await vm.runScratchpadCheck(mode: nil) } }
                        .buttonStyle(.bordered)
                    Button("Polish (Human)") { Task { await vm.runScratchpadCheck(mode: "minimal_edit") } }
                        .buttonStyle(.borderedProminent)
                    Button("Condense") { Task { await vm.runScratchpadCheck(mode: "condense") } }
                        .buttonStyle(.bordered)
                    Button("Buy Time") { Task { await vm.runScratchpadCheck(mode: "buy_time") } }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button("Act vs. Wait?") { Task { await vm.askSecondBrainDecision() } }
                        .buttonStyle(.bordered)
                }

                if let dec = vm.scratchDecision {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(dec.presentation.headline.isEmpty ? "Looks clean for \(dec.presentation.audienceBadge)" : dec.presentation.headline)")
                            .font(.system(size: 12, weight: .semibold))
                        if let sub = dec.presentation.subline {
                            Text(sub).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        if !dec.recalledMemories.isEmpty {
                            Text("Recalled from Second Brain:").font(.system(size: 11, weight: .medium)).padding(.top, 2)
                            ForEach(dec.recalledMemories.prefix(3), id: \.id) { mem in
                                Text("• [\(mem.sourceType)] \(mem.title): \(mem.excerpt)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                }

                if let rw = vm.scratchRewrite {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Suggested (\(rw.mode)) · \(rw.providerId)").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                            Spacer()
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(rw.rewritten, forType: .string)
                                vm.statusBanner = "Copied to clipboard."
                            }
                            .controlSize(.small)
                            Button("Replace Draft") { vm.scratchDraft = rw.rewritten }
                                .controlSize(.small)
                        }
                        Text(rw.rewritten)
                            .font(.system(size: 13))
                            .textSelection(.enabled)
                        if !rw.passedInvariants {
                            Text("Warning: \(rw.rejectedReasons.joined(separator: ", "))")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                }

                if let advice = vm.scratchAdvice {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Second Brain: \(advice.recommendedChoice.rawValue.uppercased()) — \(advice.shortReason)")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Buy-time option: \"\(advice.waitReplyDraft)\"")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        HStack(spacing: 8) {
                            Button("Use Buy-Time Reply") { vm.scratchDraft = advice.waitReplyDraft }
                                .controlSize(.small)
                            Button("Log: Wait \(advice.suggestedWaitMinutes)m") {
                                Task { await vm.logDecisionChoice(.wait, waitMinutes: advice.suggestedWaitMinutes) }
                            }
                            .controlSize(.small)
                            Button("Log: Do Nothing") {
                                Task { await vm.logDecisionChoice(.noAction) }
                            }
                            .controlSize(.small)
                            Button("Log: Acted") {
                                Task { await vm.logDecisionChoice(.actNow) }
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private var secondBrainTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    TextField("Search portable Second Brain RAG (memories, decisions, voice, docs)…", text: $vm.ragQuery)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await vm.runRAGSearch() } }
                    Button("Search") { Task { await vm.runRAGSearch() } }
                    Button("Export Bundle") { Task { await vm.exportVaultToFile() } }
                    Button("Import / Merge") { Task { await vm.importVaultFromFile() } }
                }

                if !vm.ragResults.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Search matches").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        ForEach(vm.ragResults, id: \.id) { hit in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("[\(hit.sourceType)] \(hit.title) (\(String(format: "%.2f", hit.score)))")
                                    .font(.system(size: 12, weight: .medium))
                                Text(hit.excerpt).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("Add Portable Memory").font(.system(size: 12, weight: .semibold))
                    HStack {
                        Picker("Kind", selection: $vm.newMemoryKind) {
                            ForEach(MemoryKind.allCases, id: \.self) { k in Text(k.rawValue).tag(k) }
                        }
                        .frame(width: 140)
                        TextField("Title (e.g. 'Client X hates Friday surprises')", text: $vm.newMemoryTitle)
                            .textFieldStyle(.roundedBorder)
                    }
                    TextField("Details (e.g. 'Always wait 24h before committing to scope changes with them')", text: $vm.newMemoryContent)
                        .textFieldStyle(.roundedBorder)
                    HStack {
                        TextField("Tags (comma separated)", text: $vm.newMemoryTags)
                            .textFieldStyle(.roundedBorder)
                        Button("Save Memory") { Task { await vm.addNewMemory() } }
                            .buttonStyle(.borderedProminent)
                    }
                }

                Divider()

                // Open Loops & Solved Tracker (Workplace, Personal, Love Life)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Open Loops · What's Left To Do vs. Solved")
                            .font(.system(size: 12.5, weight: .semibold))
                        Spacer()
                        Picker("", selection: $vm.loopFilterArea) {
                            Text("All").tag("all")
                            Text("Work").tag("work")
                            Text("Personal").tag("personal")
                            Text("Love").tag("love")
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 240)
                    }

                    HStack(spacing: 6) {
                        Picker("", selection: $vm.newLoopArea) {
                            Text("Work").tag(LifeArea.work)
                            Text("Personal").tag(LifeArea.personal)
                            Text("Love").tag(LifeArea.love)
                        }
                        .labelsHidden()
                        .frame(width: 95)
                        TextField("Who (person / team)", text: $vm.newLoopPerson)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 145)
                        TextField("What's open / left to do…", text: $vm.newLoopTitle)
                            .textFieldStyle(.roundedBorder)
                        Button("Add") { Task { await vm.addNewOpenLoop() } }
                            .buttonStyle(.borderedProminent)
                    }

                    let filteredLoops = vm.openLoops.filter { vm.loopFilterArea == "all" || $0.area.rawValue == vm.loopFilterArea }
                    if filteredLoops.isEmpty {
                        Text("No open loops tracked yet. Add items from work, personal, or love life — the RAG recalls them automatically when you talk to that person.")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    } else {
                        ForEach(filteredLoops.reversed().prefix(12)) { loop in
                            HStack(spacing: 8) {
                                Text(loop.area.rawValue.uppercased())
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(loop.title) · \(loop.personOrRoom)")
                                        .font(.system(size: 12, weight: .medium))
                                        .strikethrough(loop.status == .solved)
                                        .foregroundStyle(loop.status == .solved ? .secondary : .primary)
                                    if !loop.details.isEmpty {
                                        Text(loop.details).font(.system(size: 10.5)).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if loop.status != .solved {
                                    Button("Mark Solved") {
                                        Task { await vm.toggleOpenLoopStatus(loop, next: .solved) }
                                    }
                                    .controlSize(.mini)
                                } else {
                                    Button("Reopen") {
                                        Task { await vm.toggleOpenLoopStatus(loop, next: .open) }
                                    }
                                    .controlSize(.mini)
                                }
                            }
                            .padding(7)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("Pending & Recent Decisions (\(vm.decisions.count))").font(.system(size: 12, weight: .semibold))
                    if vm.decisions.isEmpty {
                        Text("No decisions logged yet. Use 'Act vs. Wait?' whenever you're put on the spot.")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    } else {
                        ForEach(vm.decisions.reversed().prefix(8)) { d in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(d.title) · [\(d.choice.rawValue) / \(d.status.rawValue)]")
                                        .font(.system(size: 12, weight: .medium))
                                    Text(d.reasoning).font(.system(size: 11)).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(8)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("Portable Voice Guide (voice.md — synced across all machines)").font(.system(size: 12, weight: .semibold))
                    TextEditor(text: $vm.voiceMarkdown)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(height: 110)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))
                    Button("Save Voice Guide") { Task { await vm.saveSettings() } }
                }
            }
        }
    }

    private var settingsTab: some View {
        Form {
            Section("Cheap LLM Provider (Pluggable)") {
                Picker("Provider", selection: $vm.config.provider) {
                    Text("OpenRouter (any cheap model)").tag(LLMProviderKind.openRouter)
                    Text("Gemini Flash API (Google AI Studio)").tag(LLMProviderKind.gemini)
                    Text("OpenAI-compatible").tag(LLMProviderKind.openAICompatible)
                    Text("Local Ollama ($0 offline)").tag(LLMProviderKind.ollama)
                }
                TextField("Model (e.g. gemini-3.5-flash-lite)", text: $vm.config.model)
                TextField("Base URL", text: $vm.config.baseURL)
                SecureField("API Key (stored locally 0600, never in git)", text: $vm.config.apiKey)
            }

            Section("Behavior & Office Mode") {
                Toggle("Office / Stealth Mode (subtle monochrome dot + neutral labels)", isOn: $vm.config.stealthMode)
                Toggle("Burst Buffer (hold 3rd consecutive message into newline)", isOn: $vm.config.burstEnabled)
                Toggle("Decision Helper ('Wait is also an option')", isOn: $vm.config.decisionHelperEnabled)
                Picker("Work chats privacy band", selection: $vm.config.workPrivacyBand) {
                    Text("Redacted Cloud (strips secrets/PII)").tag(PrivacyBand.redactedCloud)
                    Text("Local Only (Ollama only)").tag(PrivacyBand.localOnly)
                    Text("Cloud OK").tag(PrivacyBand.cloudOk)
                }
            }

            Section("Portable Vault & Permissions") {
                TextField("Vault folder (point to iCloud/Git/Syncthing for all machines)", text: $vm.config.vaultPath)
                HStack {
                    Text("macOS Accessibility (for Slack Desktop):")
                    Spacer()
                    Text(vm.accessibilityGranted ? "Granted" : "Not granted")
                        .foregroundStyle(vm.accessibilityGranted ? .green : .orange)
                    Button("Open Settings") { vm.axAdapter.openAccessibilitySettings() }
                }
                HStack {
                    Text("macOS Screen Recording (on-device Vision OCR):")
                    Spacer()
                    Text(vm.screenRecordingGranted ? "Granted" : "Not granted")
                        .foregroundStyle(vm.screenRecordingGranted ? .green : .orange)
                    Button("Open Settings") {
                        _ = vm.screenAdapter.requestScreenRecordingPermission()
                        vm.screenAdapter.openScreenRecordingSettings()
                    }
                }
                HStack {
                    Text("Local Chrome Extension Bridge:")
                    Spacer()
                    Text("http://127.0.0.1:\(vm.config.bridgePort)")
                        .font(.system(.body, design: .monospaced))
                }
            }

            HStack {
                Spacer()
                Button("Save Settings") { Task { await vm.saveSettings() } }
                    .buttonStyle(.borderedProminent)
            }
        }
        .formStyle(.grouped)
    }

    private var reviewTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Last 7 Days (Content-Free Telemetry)").font(.system(size: 13, weight: .semibold))
            if let t = vm.telemetry {
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
                    GridRow {
                        statCard("Clean 1st-Return", "\(Int((t.cleanFirstReturnRate * 100).rounded()))%")
                        statCard("Bursts Held", "\(t.burstsHeld)")
                        statCard("Waits Chosen", "\(t.waitsChosen)")
                    }
                    GridRow {
                        statCard("Rewrites Applied", "\(t.rewritesAccepted)")
                        statCard("Overrides", "\(t.overrides)")
                        statCard("Panics", "\(t.panics)")
                    }
                }
            }
            Text("Raw chat messages are never saved to telemetry. Only counts and outcome kinds are recorded.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer()
        }
    }

    private func statCard(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 22, weight: .semibold))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }
}

public struct LiveGateView: View {
    @ObservedObject var vm: AppViewModel

    public init(vm: AppViewModel) {
        self.vm = vm
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("YOUR LIVE ROOM")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .tracking(1.4)
                            .foregroundStyle(.secondary)
                        if let snapshot = vm.activeSnapshot {
                            Text(snapshot.toConversationRef().title)
                                .font(.system(size: 25, weight: .bold, design: .rounded))
                            Text("\(snapshot.platform.rawValue.capitalized) · following the frontmost conversation")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Open a chat and CGuard follows")
                                .font(.system(size: 25, weight: .bold, design: .rounded))
                            Text("Nothing is being simulated here. CGuard works beside the chat app you already use.")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button {
                        Task { await vm.refreshActiveContext() }
                    } label: {
                        Label(vm.isBusy ? "Checking…" : "Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.isBusy)
                }
                .padding(.bottom, 2)

                if !vm.accessibilityGranted {
                    permissionCallout
                } else if let snapshot = vm.activeSnapshot {
                    liveRoom(snapshot)
                } else {
                    emptyRoom
                }

                HStack(spacing: 14) {
                    Label("No message is sent from CGuard", systemImage: "lock.shield")
                    Spacer()
                    Button("Read screen") { Task { await vm.readLiveRoom() } }
                        .buttonStyle(.bordered)
                        .disabled(vm.isBusy || !vm.screenRecordingGranted)
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            .padding(22)
        }
    }

    private var permissionCallout: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("CGuard needs access to follow the active composer", systemImage: "hand.raised.fill")
                .font(.system(size: 14, weight: .semibold))
            Text("Turn on CGuard in System Settings → Privacy & Security → Accessibility. This lets it read the focused chat and protect the send moment; it does not send messages for you.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text("Already enabled? Remove the old CGuard entry with −, then add /Applications/CGuard.app with + and enable it again.")
                .foregroundStyle(.secondary)
            Button("Open Accessibility Settings") {
                _ = vm.axAdapter.isAccessibilityGranted(prompt: true)
                vm.axAdapter.openAccessibilitySettings()
            }
                .buttonStyle(.borderedProminent)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var emptyRoom: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 24))
                .foregroundStyle(.secondary)
            Text("Put Slack or Discord in front")
                .font(.system(size: 16, weight: .semibold))
            Text("CGuard will show the room context here, then surface help only when your draft needs a second look. WhatsApp and Telegram are reached through their browser surfaces; this window stays the same.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func liveRoom(_ snapshot: AXSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let brief = vm.activeBrief {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("ROOM READ").font(.system(size: 10, weight: .bold, design: .rounded)).tracking(1.2).foregroundStyle(.secondary)
                        Spacer()
                        Text(brief.roomMood.uppercased()).font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    Text(brief.summary.isEmpty ? "CGuard is watching the room context." : brief.summary)
                        .font(.system(size: 15, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                    if !brief.waitLabel.isEmpty {
                        Text(brief.waitLabel).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            if !snapshot.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("YOUR DRAFT").font(.system(size: 10, weight: .bold, design: .rounded)).tracking(1.2).foregroundStyle(.secondary)
                        Spacer()
                        if let decision = vm.activeDecision {
                            Text(decision.presentation.headline.isEmpty ? decision.verdict.rawValue.uppercased() : decision.presentation.headline)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(decision.verdict == .red ? .red : .orange)
                        }
                    }
                    Text(snapshot.draftText)
                        .font(.system(size: 15))
                        .fixedSize(horizontal: false, vertical: true)
                    if let decision = vm.activeDecision, let subline = decision.presentation.subline, !subline.isEmpty {
                        Text(subline).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        Button("Make it human") { Task { await vm.rewriteActiveDraft(mode: "minimal_edit") } }.buttonStyle(.borderedProminent)
                        Button("Buy time") { Task { await vm.rewriteActiveDraft(mode: "buy_time") } }.buttonStyle(.bordered)
                        Button("Park 30m") { Task { await vm.parkActiveDraft() } }.buttonStyle(.bordered)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                Text("No draft is active. CGuard is standing by; your chat remains the main surface.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .tracking(1.4)
            .foregroundStyle(.secondary)
    }
}

private struct PermissionCard: View {
    let title: String
    let detail: String
    let granted: Bool
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .foregroundStyle(granted ? .green : .orange)
                Text(granted ? "READY" : "NEEDED")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            if !granted {
                Button("Open Settings", action: action).buttonStyle(.link).font(.system(size: 11))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct IntegrationLine: View {
    let name: String
    let detail: String
    let state: String

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(Color.accentColor.opacity(0.75)).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Text(state).font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}
