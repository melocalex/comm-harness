import AppKit
import CommHarnessCore
import SwiftUI

private final class DraftClearanceStore: @unchecked Sendable {
    private let lock = NSLock()
    private var editor = ""
    private var clearedDraft: String = ""
    private var overrideDraft: String = ""
    private var overrideExpiresAt: Date = .distantPast

    func invalidate(editor: String = "") {
        lock.withLock {
            self.editor = editor
            clearedDraft = ""
            overrideDraft = ""
            overrideExpiresAt = .distantPast
        }
    }

    func setCleared(_ text: String, editor: String) {
        lock.withLock {
            self.editor = editor
            clearedDraft = text
        }
    }

    func revokeClearedIfMatches(_ text: String) {
        lock.withLock {
            if clearedDraft == text { clearedDraft = "" }
        }
    }

    func armOverride(_ text: String, editor: String, durationSeconds: TimeInterval = 8.0) {
        lock.withLock {
            self.editor = editor
            overrideDraft = text
            overrideExpiresAt = Date().addingTimeInterval(durationSeconds)
        }
    }

    func checkSyncState(for live: String, editor: String) -> (overridden: Bool, cleared: Bool) {
        lock.withLock {
            guard editor == self.editor else { return (false, false) }
            if overrideDraft != live { overrideDraft = "" }
            if clearedDraft != live { clearedDraft = "" }
            let now = Date()
            if overrideDraft == live && now <= overrideExpiresAt {
                overrideDraft = ""
                overrideExpiresAt = .distantPast
                return (true, false)
            }
            return (false, clearedDraft == live)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let configStore = ConfigStore()
    private lazy var engine = HarnessEngine(configStore: configStore)
    private let axAdapter = SlackAXAdapter()
    private let screenAdapter = ScreenVisionAdapter()
    private let keyGate = KeyGate()
    private let overlay = OverlayController()
    private var reviewingSend = false
    private let clearance = DraftClearanceStore()
    private var bridge: LocalHTTPBridge?

    private var statusItem: NSStatusItem?
    private var workspaceWindow: NSWindow?
    private var viewModel: AppViewModel?

    private var pollTimer: Timer?
    private var typingDebounceTimer: Timer?
    private var nilSnapshotTicks: Int = 0
    private var lastSnapshot: AXSnapshot? {
        didSet {
            if oldValue?.editorKey != lastSnapshot?.editorKey || oldValue?.draftText != lastSnapshot?.draftText {
                clearance.invalidate(editor: lastSnapshot?.editorKey ?? "")
            }
        }
    }
    private var lastEvaluatedDraft: String = ""
    private var lastDecision: EvaluationDecision?
    private var lastBriefedRoomKey: String = ""
    private var lastProactiveBrief: ProactiveRoomBrief?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory) // Subtle menu-bar-only app (no Dock icon)

        let vm = AppViewModel(engine: engine, axAdapter: axAdapter, screenAdapter: screenAdapter)
        self.viewModel = vm

        setupMenuBar()
        setupOverlayCallbacks()
        setupKeyGate()
        startHTTPBridge()
        startSlackPolling()

        // Open workspace on first launch unless started with --background
        let startHidden = CommandLine.arguments.contains("--background")
        Task {
            await updateMenuBarTitle()
            if !startHidden {
                openWorkspaceWindow()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        pollTimer?.invalidate()
        keyGate.stop()
        bridge?.stop()
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "shield", accessibilityDescription: "CGuard")
        item.button?.font = NSFont.systemFont(ofSize: 10)
        self.statusItem = item
        rebuildMenu()
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Open CGuard (⌘⇧S)", action: #selector(menuOpenWorkspace), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Read Screen Now · Vision OCR (⌘⇧R)", action: #selector(menuReadScreenNow), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())

        let stealthItem = NSMenuItem(title: "Toggle Office / Stealth Mode (⌘⇧H)", action: #selector(menuToggleStealth), keyEquivalent: "")
        menu.addItem(stealthItem)

        let pauseItem = NSMenuItem(title: "Pause Active Chat (1h)", action: #selector(menuPauseActiveChat), keyEquivalent: "")
        menu.addItem(pauseItem)

        let panicItem = NSMenuItem(title: "Panic / Passthrough All (⌘⇧⌥P)", action: #selector(menuTogglePanic), keyEquivalent: "")
        menu.addItem(panicItem)

        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Grant Accessibility Permission…", action: #selector(menuOpenAccessibility), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(menuQuit), keyEquivalent: "q"))

        for mItem in menu.items {
            mItem.target = self
        }
        statusItem?.menu = menu
    }

    private func syncPrivacy(_ enabled: Bool) {
        if viewModel?.config.stealthMode != enabled { viewModel?.config.stealthMode = enabled }
        guard overlay.privateMode != enabled else { return }
        overlay.privateMode = enabled
        overlay.resetConfirmation()
        overlay.hideChip()
    }

    private func updateMenuBarTitle() async {
        let state = await engine.runtimeState()
        syncPrivacy(state.stealthMode)
        if state.panicMode {
            statusItem?.button?.image = NSImage(systemSymbolName: "shield.slash", accessibilityDescription: "CGuard paused")
            statusItem?.button?.toolTip = "Paused (Passthrough)"
        } else if state.stealthMode {
            statusItem?.button?.image = NSImage(systemSymbolName: "shield.lefthalf.filled", accessibilityDescription: "CGuard")
            statusItem?.button?.toolTip = "CGuard (Office Mode)"
        } else {
            statusItem?.button?.image = NSImage(systemSymbolName: "shield.fill", accessibilityDescription: "CGuard")
            statusItem?.button?.toolTip = "CGuard Active"
        }
    }

    private func startHTTPBridge() {
        Task {
            let cfg = await engine.currentConfig()
            let b = LocalHTTPBridge(engine: engine, port: cfg.bridgePort, authToken: cfg.bridgeToken)
            let screenRef = self.screenAdapter
            let engineRef = self.engine
            b.onReadScreenRequest = {
                let profiles = await engineRef.listProfiles()
                let res = try await screenRef.captureAndReadWindow(windowID: nil, knownProfiles: profiles)
                return res.layout
            }
            b.onLiveStatusRequest = { [self] in
                let stealth = await self.engine.runtimeState().stealthMode
                return await MainActor.run {
                    let axOk = self.axAdapter.isAccessibilityGranted(prompt: false)
                    let scrOk = self.screenAdapter.isScreenRecordingGranted()
                    guard let snap = self.lastSnapshot else {
                        return LiveActiveStatus(
                            active: false,
                            appName: "",
                            roomTitle: "",
                            draftText: "",
                            accessibilityGranted: axOk,
                            screenRecordingGranted: scrOk,
                            keyGateRunning: self.keyGate.isRunning,
                            decision: nil,
                            proactiveBrief: stealth ? nil : self.lastProactiveBrief
                        )
                    }
                    return LiveActiveStatus(
                        active: true,
                        appName: stealth ? "" : snap.platform.rawValue,
                        roomTitle: stealth ? "" : snap.windowTitle,
                        draftText: stealth ? "" : snap.draftText,
                        accessibilityGranted: axOk,
                        screenRecordingGranted: scrOk,
                        keyGateRunning: self.keyGate.isRunning,
                        decision: (stealth || snap.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ? nil : self.lastDecision,
                        proactiveBrief: stealth ? nil : self.lastProactiveBrief
                    )
                }
            }
            b.onLiveRewriteRequest = { [self] mode in
                let snap = await MainActor.run { self.lastSnapshot }
                guard let snap, !snap.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return nil
                }
                let req = EvaluateRequest(conversation: snap.toConversationRef(), draft: snap.draftText, window: snap.recentRows)
                return await self.engine.rewrite(req, mode: mode)
            }
            b.onLiveApplyTextRequest = { [self] newText in
                await MainActor.run {
                    let ok = self.axAdapter.replaceFocusedDraft(with: newText)
                    if ok {
                        self.keyGate.updateState(policy: .pass, activeInSupportedApp: true)
                    }
                    return ok
                }
            }
            do {
                try b.start()
                self.bridge = b
            } catch {
                NSLog("[CommHarness] Could not start HTTP bridge on port %d: %@", cfg.bridgePort, error.localizedDescription)
            }
        }
    }

    private func setupKeyGate() {
        keyGate.onToggleStealth = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                _ = await self.engine.toggleStealthMode()
                await self.updateMenuBarTitle()
                if let snap = self.lastSnapshot {
                    await self.evaluateSnapshot(snap, force: true)
                }
            }
        }

        keyGate.onOpenScratchpad = { [weak self] in
            Task { @MainActor in
                self?.openWorkspaceWindow()
            }
        }

        keyGate.onReadScreen = { [weak self] in
            Task { @MainActor in
                await self?.triggerScreenReadNow()
            }
        }

        keyGate.onPanic = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                await self.engine.setPanicMode(true)
                self.overlay.hideAll()
                await self.updateMenuBarTitle()
            }
        }

        keyGate.onBurstHeld = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                let snap = self.axAdapter.captureFocusedSnapshot() ?? self.lastSnapshot
                guard let snap else { return }
                self.lastSnapshot = snap
                let ref = snap.toConversationRef()
                let isStealth = await self.engine.runtimeState().stealthMode
                let burstDecision = EvaluationDecision(
                    verdict: .yellow,
                    severity: .c2,
                    action: .holdBurstNewline,
                    reasons: [ReasonFinding(code: .burstN, detail: isStealth ? "Pause" : "Burst · 3+ msgs in 30s")],
                    roomHeat: .warm,
                    myUnansweredCount: 3,
                    audience: AudienceProfile(key: ref.entityKey, displayName: isStealth ? "Chat" : ref.title, domain: .workInternal),
                    presentation: DisplayPresentation(
                        stealthMode: isStealth,
                        dotStyle: isStealth ? "muted_alert" : "amber",
                        chipText: isStealth ? "·" : "burst held",
                        headline: isStealth ? "Review before sending" : "Hold on — burst blocked",
                        subline: isStealth ? "Pause before sending." : "Wait 5s and combine into one clear message.",
                        audienceBadge: isStealth ? "·" : ref.title
                    ),
                    cooldownSeconds: 5,
                    evaluatedByLLM: false
                )
                self.lastDecision = burstDecision
                self.keyGate.updateState(policy: .interceptPanel, activeInSupportedApp: true, isProcessingDraft: false)
                self.overlay.hideChip()
                self.overlay.showInterventionPanel(decision: burstDecision, rewrite: nil, resetCooldown: true)
            }
        }

        let axRef = self.axAdapter
        let clearanceRef = self.clearance
        keyGate.onSyncReturnCheck = {
            guard let liveRaw = axRef.readLiveDraftFast(timeoutSeconds: 0.03) else {
                return nil
            }
            let live = liveRaw.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if live.isEmpty {
                return nil
            }
            let state = clearanceRef.checkSyncState(for: live, editor: liveRaw.key)
            if state.overridden {
                return .pass
            }
            if Tier0Engine.isDirectInsult(live) {
                return .interceptHardC3
            }
            if live.hasPrefix("*") { return .pass }
            // Gate-Until-AI-Cleared: ANY non-trivial draft (>= 15 chars) that hasn't been cleared by Gemini yet
            // holds Return synchronously so pastes, typos ("retaraded"), and subtle hostility can NEVER slip through!
            if live.count >= 15 && !state.cleared {
                return .interceptPanel
            }
            return nil
        }

        keyGate.onPasteDetected = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.typingDebounceTimer?.invalidate()
                guard let snap = self.axAdapter.captureFocusedSnapshot() else { return }
                self.lastSnapshot = snap
                self.viewModel?.activeSnapshot = snap
                let trimmed = snap.draftText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                await self.evaluateSnapshot(snap, force: true, requireLLMForLongDraft: trimmed.count >= 15)
            }
        }

        keyGate.onReturnIntercepted = { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard !self.reviewingSend, let snap = self.axAdapter.captureFocusedSnapshot() else { return }
                self.reviewingSend = true
                defer { self.reviewingSend = false }
                self.lastSnapshot = snap
                self.viewModel?.activeSnapshot = snap
                let draft = snap.draftText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !draft.isEmpty else { return }
                self.lastDecision = nil

                // Show calm checking state while running full Tier0 + Gemini evaluation on this exact draft
                self.overlay.showStatus("CGuard · Checking draft…", ready: true) {}
                await self.evaluateSnapshot(snap, force: true, requireLLMForLongDraft: true)

                guard let live = self.axAdapter.captureFocusedSnapshot(),
                      live.bundleId == snap.bundleId, live.editorKey == snap.editorKey,
                      live.draftText == snap.draftText, let dec = self.lastDecision else {
                    self.overlay.hideChip()
                    return
                }
                if dec.action == .pass || dec.action == .warnChip {
                    // Never replay a delayed Return into a potentially different editor.
                    self.clearance.setCleared(draft, editor: snap.editorKey)
                    self.overlay.hideAll()
                    self.keyGate.updateState(policy: .pass, activeInSupportedApp: true, isProcessingDraft: false)
                    self.overlay.showStatus("Checked · Send again to confirm", ready: true) {}
                    return
                }

                // Risky -> keep blocked, show Obsidian popup with 5s hold + clean rewrite!
                self.overlay.hideChip()
                self.overlay.showInterventionPanel(decision: dec, rewrite: self.overlay.rewriteResult, resetCooldown: !self.overlay.isPanelVisible)
                if self.overlay.rewriteResult == nil || Tier0Engine.isDirectInsult(self.overlay.rewriteResult?.rewritten ?? "") {
                    await self.requestRewriteForActiveSnapshot(mode: dec.decisionSupport?.detected == true ? "buy_time" : "minimal_edit")
                }
            }
        }

        keyGate.onReturnPassed = { [weak self] in
            Task { @MainActor in
                guard let self, let snap = self.lastSnapshot else { return }
                await self.engine.recordMessageSent(conversation: snap.toConversationRef(), outcomeKind: "clean_send")
                self.lastEvaluatedDraft = ""
                self.overlay.hideAll()
            }
        }

        _ = keyGate.start()
    }

    private func setupOverlayCallbacks() {
        overlay.onApplyText = { [weak self] newText in
            guard let self, let expected = self.lastSnapshot,
                  let live = self.axAdapter.captureFocusedSnapshot(),
                  live.bundleId == expected.bundleId, live.editorKey == expected.editorKey,
                  live.draftText == expected.draftText, !live.draftText.isEmpty,
                  !Tier0Engine.isDirectInsult(newText),
                  self.axAdapter.replaceFocusedDraft(with: newText, expectedOriginal: expected.draftText) else {
                NSSound.beep()
                return
            }
            self.lastEvaluatedDraft = ""
            self.overlay.hideDetailPanel()
            let ref = expected.toConversationRef()
            let original = expected.draftText
            Task {
                await self.engine.recordAcceptedRewrite(conversation: ref, originalDraft: original, acceptedText: newText)
            }
        }

        overlay.onRequestRewrite = { [weak self] mode in
            Task { @MainActor in
                await self?.requestRewriteForActiveSnapshot(mode: mode)
            }
        }

        overlay.onParkDraft = { [weak self] minutes in
            Task { @MainActor in
                guard let self, let snap = self.lastSnapshot else { return }
                let ref = snap.toConversationRef()
                do {
                    try await self.engine.parkFromGate(entityKey: ref.entityKey, title: ref.title, text: snap.draftText, minutes: minutes)
                } catch {
                    self.overlay.showStatus("Draft parked in memory only", ready: false) {}
                }
            }
        }

        overlay.onSendOriginal = { [weak self] in
            guard let self else { return }
            guard let expected = self.lastSnapshot, let live = self.axAdapter.readLiveDraftFast(),
                  live.key == expected.editorKey, live.text == expected.draftText, !live.text.isEmpty else { return }
            let exactDraft = live.text
            self.clearance.armOverride(exactDraft, editor: live.key, durationSeconds: 8.0)
            self.keyGate.resetBurstWindow()
        }
    }

    private func startSlackPolling() {
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.20, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let trusted = self.axAdapter.isAccessibilityGranted()
                if self.viewModel?.accessibilityGranted != trusted {
                    self.viewModel?.accessibilityGranted = trusted
                    self.viewModel?.statusBanner = nil
                }
                let runtime = await self.engine.runtimeState()
                if self.overlay.privateMode != runtime.stealthMode { await self.updateMenuBarTitle() }
                let paused = runtime.panicMode
                if trusted && !paused && !self.keyGate.isRunning { _ = self.keyGate.start() }
                let bundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
                let isSupportedFrontmost = SlackAXAdapter.supportedBundles[bundle] != nil
                let running = trusted && !paused && self.keyGate.isRunning
                if self.viewModel?.keyGateAvailable != running { self.viewModel?.keyGateAvailable = running }
                guard trusted, !paused, let snap = self.axAdapter.captureFocusedSnapshot() else {
                    if self.viewModel?.composerFocused == true { self.viewModel?.composerFocused = false }
                    if paused || !trusted { self.viewModel?.activeSnapshot = nil }
                    if isSupportedFrontmost && !paused && self.lastSnapshot != nil && self.nilSnapshotTicks < 2 {
                        // Brief Electron AX re-render grace (up to 400ms) so the panel never drops out mid-paste
                        self.nilSnapshotTicks += 1
                        return
                    }
                    self.nilSnapshotTicks = 0
                    self.keyGate.updateState(policy: .pass, activeInSupportedApp: isSupportedFrontmost)
                    self.lastSnapshot = nil
                    self.lastEvaluatedDraft = ""
                    self.lastDecision = nil
                    self.overlay.hideDetailPanel()
                    if !trusted && !paused && isSupportedFrontmost {
                        self.overlay.showStatus("CGuard · Enable Accessibility", ready: false) { [weak self] in
                            _ = self?.axAdapter.isAccessibilityGranted(prompt: true)
                            self?.axAdapter.openAccessibilitySettings()
                        }
                    } else { self.overlay.hideChip() }
                    return
                }
                self.nilSnapshotTicks = 0
                if self.viewModel?.composerFocused != true { self.viewModel?.composerFocused = true }
                let roomChanged = self.lastSnapshot?.editorKey != snap.editorKey
                let draftChanged = self.lastSnapshot?.draftText != snap.draftText
                let pasteSizedChange = abs(snap.draftText.count - (self.lastSnapshot?.draftText.count ?? 0)) >= 8
                if draftChanged || roomChanged {
                    self.overlay.resetConfirmation()
                    self.overlay.rewriteResult = nil
                }

                if roomChanged {
                    self.typingDebounceTimer?.invalidate()
                    self.lastEvaluatedDraft = ""
                    self.lastDecision = nil
                    self.viewModel?.activeDecision = nil
                    self.overlay.hideAll()
                    self.overlay.rewriteResult = nil
                    self.keyGate.resetBurstWindow()
                    self.keyGate.updateState(policy: .pass, activeInSupportedApp: true, isProcessingDraft: false)
                }

                self.lastSnapshot = snap
                self.viewModel?.activeSnapshot = snap

                if draftChanged || roomChanged {
                    let trimmed = snap.draftText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty {
                        self.typingDebounceTimer?.invalidate()
                        self.lastEvaluatedDraft = ""
                        self.lastDecision = nil
                        self.overlay.hideDetailPanel()
                        self.overlay.rewriteResult = nil
                        self.keyGate.updateState(policy: .pass, activeInSupportedApp: true, isProcessingDraft: false)
                        await self.evaluateSnapshot(snap, force: false)
                        return
                    }

                    // Keep Return blocked while typing/processing risky drafts — ZERO flicker (do NOT hide panel per letter!)
                    let instantRisky = Tier0Engine.isDirectInsult(trimmed)
                    self.keyGate.updateState(
                        policy: instantRisky ? .interceptHardC3 : .pass,
                        activeInSupportedApp: true,
                        isProcessingDraft: true
                    )

                    // Debounce full evaluation & UI update by 450ms after typing pauses so panel never flickers per letter
                    self.typingDebounceTimer?.invalidate()
                    if pasteSizedChange || instantRisky {
                        await self.evaluateSnapshot(snap, force: true)
                        return
                    }
                    let capturedSnap = snap
                    self.typingDebounceTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
                        Task { @MainActor in
                            guard let self, self.lastSnapshot?.draftText == capturedSnap.draftText else { return }
                            await self.evaluateSnapshot(capturedSnap, force: false)
                        }
                    }
                }
            }
        }
    }

    private func evaluateSnapshot(_ snap: AXSnapshot, force: Bool, requireLLMForLongDraft: Bool = false) async {
        // Proactive pre-draft room briefing whenever the user switches to a new Slack/Discord room with visible messages
        let ref = snap.toConversationRef()
        let latestLine = snap.recentRows.last?.text.prefix(60) ?? ""
        let roomKey = "\(ref.entityKey)::\(latestLine)"
        if !snap.recentRows.isEmpty && roomKey != lastBriefedRoomKey {
            lastBriefedRoomKey = roomKey
            Task {
                let brief = await self.engine.briefRoomBeforeDraft(conversation: ref, window: snap.recentRows)
                await MainActor.run {
                    self.lastProactiveBrief = brief
                    self.viewModel?.activeBrief = brief
                }
            }
        }

        let draft = snap.draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.isEmpty {
            lastEvaluatedDraft = ""
            viewModel?.activeDecision = nil
            keyGate.updateState(policy: .pass, activeInSupportedApp: true)
            let ready = keyGate.isRunning
            overlay.showStatus(ready ? "CGuard · Connected" : "CGuard · Keyboard unavailable", ready: ready) { [weak self] in
                self?.viewModel?.selectedTab = 0
                self?.openWorkspaceWindow()
            }
            return
        }
        if !force && draft == lastEvaluatedDraft {
            return
        }
        lastEvaluatedDraft = draft

        let req = EvaluateRequest(
            conversation: snap.toConversationRef(),
            draft: draft,
            window: snap.recentRows,
            isSendIntent: requireLLMForLongDraft,
            useLLM: false
        )
        var decision = await engine.evaluate(req)
        if (draft.count >= 15 || requireLLMForLongDraft) && decision.severity < .c2 {
            var enriched = req
            enriched.useLLM = true
            decision = await engine.evaluate(enriched)
        }
        guard lastSnapshot?.editorKey == snap.editorKey, lastSnapshot?.draftText == snap.draftText else { return }
        self.lastDecision = decision
        viewModel?.activeDecision = decision

        if decision.action == .interceptPanel || decision.action == .interceptHardC3 || decision.action == .holdBurstNewline || decision.action == .offerWaitDecision {
            self.clearance.revokeClearedIfMatches(draft)
            let policy: KeyGate.ReturnPolicy = decision.action == .interceptHardC3 ? .interceptHardC3 : .interceptPanel
            keyGate.updateState(policy: policy, activeInSupportedApp: true, isProcessingDraft: false)
            overlay.hideChip()
            let localAlt = Tier0Engine.softenedDraft(draft)
            let safeLocal = (localAlt != nil && !localAlt!.isEmpty && !Tier0Engine.isDirectInsult(localAlt!)) ? localAlt : nil
            let localRw = safeLocal.map {
                RewriteResult(rewritten: $0, edits: [], mode: "minimal_edit", passedInvariants: true, providerId: "local-tone")
            }
            overlay.showInterventionPanel(decision: decision, rewrite: localRw, resetCooldown: !overlay.isPanelVisible)
            // Always upgrade with natural LLM reformulation in background so hostile leftovers get cleaned up too!
            if draft.count >= 12 {
                await requestRewriteForActiveSnapshot(mode: decision.decisionSupport?.detected == true ? "buy_time" : "minimal_edit")
            }
            return
        }

        // Draft verified clean by Tier0 + Gemini -> mark cleared so pressing Return is 0ms instant!
        self.clearance.setCleared(draft, editor: snap.editorKey)
        overlay.hideDetailPanel()
        self.overlay.updateChip(decision: decision)
        keyGate.updateState(policy: .pass, activeInSupportedApp: true, isProcessingDraft: false)
    }

    private func requestRewriteForActiveSnapshot(mode: String) async {
        guard let snap = lastSnapshot else { return }
        overlay.isLoadingRewrite = true
        let req = EvaluateRequest(conversation: snap.toConversationRef(), draft: snap.draftText, window: snap.recentRows)
        let rw = await engine.rewrite(req, mode: mode)
        overlay.isLoadingRewrite = false
        guard lastSnapshot?.editorKey == snap.editorKey, lastSnapshot?.draftText == snap.draftText else { return }
        // Safety invariant: NEVER offer a rewrite that still contains an insult!
        if rw.passedInvariants && !rw.rewritten.isEmpty && !Tier0Engine.isDirectInsult(rw.rewritten) {
            overlay.rewriteResult = rw
            if let dec = lastDecision {
                overlay.showInterventionPanel(decision: dec, rewrite: rw, resetCooldown: false)
            }
        }
    }

    private func openWorkspaceWindow() {
        if workspaceWindow == nil, let vm = viewModel {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = "CGuard"
            win.center()
            win.contentView = NSHostingView(rootView: CGuardDashboardView(viewModel: vm))
            win.isReleasedWhenClosed = false
            self.workspaceWindow = win
        }
        workspaceWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if let vm = viewModel {
            Task { await vm.refresh() }
        }
    }

    @objc private func menuOpenWorkspace() { openWorkspaceWindow() }

    @objc private func menuReadScreenNow() {
        Task { @MainActor in
            await triggerScreenReadNow()
        }
    }

    private func triggerScreenReadNow() async {
        do {
            let profiles = await engine.listProfiles()
            let ocr = try await screenAdapter.captureAndReadWindow(windowID: nil, knownProfiles: profiles)
            viewModel?.lastScreenOCR = ocr
            viewModel?.selectedTab = 0
            openWorkspaceWindow()
        } catch {
            viewModel?.statusBanner = error.localizedDescription
            viewModel?.selectedTab = 0
            openWorkspaceWindow()
        }
    }

    @objc private func menuToggleStealth() {
        Task {
            _ = await engine.toggleStealthMode()
            await updateMenuBarTitle()
            if let snap = lastSnapshot { await evaluateSnapshot(snap, force: true) }
        }
    }

    @objc private func menuPauseActiveChat() {
        guard let snap = lastSnapshot else { return }
        Task {
            await engine.pauseConversation(entityKey: snap.toConversationRef().entityKey, minutes: 60)
            overlay.hideAll()
        }
    }

    @objc private func menuTogglePanic() {
        Task {
            let cur = await engine.runtimeState().panicMode
            await engine.setPanicMode(!cur)
            keyGate.setPanic(!cur)
            if !cur { overlay.hideAll() } else { _ = keyGate.start() }
            await updateMenuBarTitle()
        }
    }

    @objc private func menuOpenAccessibility() {
        axAdapter.openAccessibilitySettings()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}

#if DEBUG
// Isolated layout smoke test. Do not acquire the desktop lock or start event monitors.
if CommandLine.arguments.contains("--preview-dashboard") {
    _ = NSApplication.shared
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let engine = HarnessEngine(configStore: ConfigStore(configDirectory: dir),
                               vault: SecondBrainVault(vaultPath: dir.appendingPathComponent("vault").path))
    let vm = AppViewModel(engine: engine, axAdapter: SlackAXAdapter())
    vm.config.stealthMode = true
    let window = NSWindow(contentRect: NSRect(x:0, y:0, width:960, height:640),
                          styleMask:[.titled,.resizable], backing:.buffered, defer:false)
    window.appearance = NSAppearance(named:.darkAqua)
    let view = NSHostingView(rootView: CGuardDashboardView(viewModel:vm))
    window.contentView = view
    window.setContentSize(NSSize(width:960,height:640))
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    view.layoutSubtreeIfNeeded()
    guard let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { exit(1) }
    view.cacheDisplay(in:view.bounds, to:bitmap)
    guard let png = bitmap.representation(using:.png, properties:[:]) else { exit(1) }
    let output = dir.appendingPathComponent("dashboard.png")
    try FileManager.default.createDirectory(at:dir, withIntermediateDirectories:true)
    try png.write(to:output)
    print(output.path)
    exit(0)
}
#endif

// Hold this descriptor until process exit, including across simultaneous launches.
let instanceLock = open(NSHomeDirectory() + "/Library/Caches/com.commharness.cguard.lock", O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
guard instanceLock >= 0, flock(instanceLock, LOCK_EX | LOCK_NB) == 0 else { exit(0) }
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
