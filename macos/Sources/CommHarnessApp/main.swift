import AppKit
import CommHarnessCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let configStore = ConfigStore()
    private lazy var engine = HarnessEngine(configStore: configStore)
    private let axAdapter = SlackAXAdapter()
    private let screenAdapter = ScreenVisionAdapter()
    private let keyGate = KeyGate()
    private let overlay = OverlayController()
    private var bridge: LocalHTTPBridge?

    private var statusItem: NSStatusItem?
    private var workspaceWindow: NSWindow?
    private var viewModel: AppViewModel?

    private var pollTimer: Timer?
    private var lastSnapshot: AXSnapshot?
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
        item.button?.title = "●" // Ultra-subtle monochrome dot in menu bar
        item.button?.font = NSFont.systemFont(ofSize: 10)
        self.statusItem = item
        rebuildMenu()
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Room Simulator & Second Brain (⌘⇧S)", action: #selector(menuOpenWorkspace), keyEquivalent: ""))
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

    private func updateMenuBarTitle() async {
        let state = await engine.runtimeState()
        if state.panicMode {
            statusItem?.button?.title = "○"
            statusItem?.button?.toolTip = "Paused (Passthrough)"
        } else if state.stealthMode {
            statusItem?.button?.title = "·"
            statusItem?.button?.toolTip = "Draft Helper (Office Mode)"
        } else {
            statusItem?.button?.title = "●"
            statusItem?.button?.toolTip = "Comm Harness Active"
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
                await MainActor.run {
                    let axOk = self.axAdapter.isAccessibilityGranted(prompt: false)
                    let scrOk = self.screenAdapter.isScreenRecordingGranted()
                    // Auto-start KeyGate if permission was just granted in System Settings
                    if axOk && !self.keyGate.isRunning {
                        _ = self.keyGate.start()
                    }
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
                            proactiveBrief: self.lastProactiveBrief
                        )
                    }
                    return LiveActiveStatus(
                        active: true,
                        appName: snap.platform.rawValue,
                        roomTitle: snap.windowTitle,
                        draftText: snap.draftText,
                        accessibilityGranted: axOk,
                        screenRecordingGranted: scrOk,
                        keyGateRunning: self.keyGate.isRunning,
                        decision: snap.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self.lastDecision,
                        proactiveBrief: self.lastProactiveBrief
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
                guard let self, let snap = self.lastSnapshot else { return }
                await self.evaluateSnapshot(snap, force: true)
            }
        }

        keyGate.onReturnIntercepted = { [weak self] _ in
            Task { @MainActor in
                guard let self, let dec = self.lastDecision else { return }
                self.overlay.showInterventionPanel(decision: dec)
                if dec.severity != .c3 {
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
            guard let self else { return }
            _ = self.axAdapter.replaceFocusedDraft(with: newText)
            if let snap = self.lastSnapshot {
                Task {
                    await self.engine.recordMessageSent(conversation: snap.toConversationRef(), outcomeKind: "rewrite_accept")
                }
            }
            // Allow next Return to send cleanly
            self.keyGate.updateState(policy: .pass, activeInSupportedApp: true)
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
                await self.engine.parkDraft(entityKey: ref.entityKey, title: ref.title, text: snap.draftText, minutes: minutes)
                _ = try? await self.engine.saveDecision(DecisionRecord(
                    title: "Parked in \(ref.title)",
                    situation: snap.draftText,
                    entityKey: ref.entityKey,
                    choice: .wait,
                    status: .waiting,
                    reasoning: "Parked for \(minutes)m from pre-send gate",
                    waitUntil: Date().addingTimeInterval(TimeInterval(minutes * 60))
                ))
            }
        }

        overlay.onSendOriginal = { [weak self] in
            guard let self else { return }
            self.keyGate.updateState(policy: .pass, activeInSupportedApp: true)
            if let snap = self.lastSnapshot {
                Task {
                    await self.engine.recordMessageSent(conversation: snap.toConversationRef(), outcomeKind: "override")
                }
            }
        }
    }

    private func startSlackPolling() {
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard let snap = self.axAdapter.captureFocusedSnapshot() else {
                    self.keyGate.updateState(policy: .pass, activeInSupportedApp: false)
                    self.overlay.hideChip()
                    return
                }
                self.lastSnapshot = snap
                await self.evaluateSnapshot(snap, force: false)
            }
        }
    }

    private func evaluateSnapshot(_ snap: AXSnapshot, force: Bool) async {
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
                }
            }
        }

        let draft = snap.draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.isEmpty {
            lastEvaluatedDraft = ""
            keyGate.updateState(policy: .pass, activeInSupportedApp: true)
            overlay.hideChip()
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
            isSendIntent: false,
            useLLM: draft.count >= 20
        )
        let decision = await engine.evaluate(req)
        self.lastDecision = decision
        self.overlay.updateChip(decision: decision)

        let policy: KeyGate.ReturnPolicy
        switch decision.action {
        case .holdBurstNewline: policy = .holdBurstNewline
        case .interceptPanel: policy = .interceptPanel
        case .interceptHardC3: policy = .interceptHardC3
        default: policy = .pass
        }
        keyGate.updateState(policy: policy, activeInSupportedApp: true)
    }

    private func requestRewriteForActiveSnapshot(mode: String) async {
        guard let snap = lastSnapshot else { return }
        overlay.isLoadingRewrite = true
        let req = EvaluateRequest(conversation: snap.toConversationRef(), draft: snap.draftText, window: snap.recentRows)
        let rw = await engine.rewrite(req, mode: mode)
        overlay.isLoadingRewrite = false
        overlay.rewriteResult = rw
        if let dec = lastDecision {
            overlay.showInterventionPanel(decision: dec, rewrite: rw)
        }
    }

    private func openWorkspaceWindow() {
        if workspaceWindow == nil, let vm = viewModel {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 680, height: 560),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = "Draft Helper"
            win.center()
            win.contentView = NSHostingView(rootView: MainWorkspaceView(vm: vm))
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

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
