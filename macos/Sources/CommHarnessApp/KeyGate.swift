import AppKit
import ApplicationServices
import CommHarnessCore
import Foundation

/// Fail-open keyboard gate using CGEventTap.
/// Invariants:
/// - Keyboard events use cached policy. Flagged mouse clicks check the AX target.
/// - Mechanical failure or timeout ALWAYS fails open (passthrough).
/// - Global shortcuts: Cmd+Shift+H (Office Stealth toggle), Cmd+Shift+S (Scratchpad), Cmd+Shift+Opt+P (Panic).
public final class KeyGate: @unchecked Sendable {
    public enum ReturnPolicy: Sendable {
        case pass
        case holdBurstNewline
        case interceptPanel
        case interceptHardC3
    }

    private let lock = NSLock()
    private var _policy: ReturnPolicy = .pass
    private var _panic: Bool = false
    private var _lastBurstReturnTime: Date = .distantPast
    private var _activeInSupportedApp: Bool = false
    private var _isProcessingDraft: Bool = false
    private var _recentReturnTimes: [Date] = []

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var watchdogTimer: Timer?

    public var onToggleStealth: (@Sendable () -> Void)?
    public var onOpenScratchpad: (@Sendable () -> Void)?
    public var onReadScreen: (@Sendable () -> Void)?
    public var onPanic: (@Sendable () -> Void)?
    public var onBurstHeld: (@Sendable () -> Void)?
    public var onSyncReturnCheck: (@Sendable () -> ReturnPolicy?)?
    public var onPasteDetected: (@Sendable () -> Void)?
    public var onReturnIntercepted: (@Sendable (ReturnPolicy) -> Void)?
    public var onReturnPassed: (@Sendable () -> Void)?

    public init() {}

    private func isSlackSendButton(_ point: CGPoint) -> Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.025)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
              let hit else { return false }
        var pid: pid_t = 0
        guard AXUIElementGetPid(hit, &pid) == .success,
              NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.tinyspeck.slackmacgap" else { return false }
        var button = hit
        var value: CFTypeRef?
        for depth in 0...2 {
            AXUIElementSetMessagingTimeout(button, 0.015)
            guard AXUIElementCopyAttributeValue(button, kAXRoleAttribute as CFString, &value) == .success else { return false }
            if value as? String == "AXButton" { break }
            guard depth < 2,
                  AXUIElementCopyAttributeValue(button, kAXParentAttribute as CFString, &value) == .success,
                  let parent = value, CFGetTypeID(parent) == AXUIElementGetTypeID() else { return false }
            button = parent as! AXUIElement
        }
        for key in [kAXDescriptionAttribute, kAXTitleAttribute] {
            if AXUIElementCopyAttributeValue(button, key as CFString, &value) == .success,
               let label = value as? String,
               ["send", "send now", "send message", "enviar", "enviar agora", "enviar mensagem"].contains(
                label.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " ?"))) { return true }
        }
        return false
    }

    public func updateState(policy: ReturnPolicy, activeInSupportedApp: Bool, isProcessingDraft: Bool = false) {
        lock.lock()
        _policy = policy
        _activeInSupportedApp = activeInSupportedApp
        _isProcessingDraft = isProcessingDraft
        lock.unlock()
    }

    public func setProcessingDraft(_ processing: Bool) {
        lock.lock()
        _isProcessingDraft = processing
        lock.unlock()
    }

    public func resetBurstWindow() {
        lock.lock()
        _recentReturnTimes.removeAll()
        lock.unlock()
    }

    public func setPanic(_ enabled: Bool) {
        lock.lock()
        _panic = enabled
        lock.unlock()
        if enabled {
            stop()
        }
    }

    public var isRunning: Bool {
        eventTap != nil
    }

    public func start() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        guard eventTap == nil else { return true }

        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.leftMouseDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let gate = Unmanaged<KeyGate>.fromOpaque(refcon).takeUnretainedValue()
                return gate.handleEvent(type: type, event: event)
            },
            userInfo: refcon
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source

        // Watchdog checks permission every 2s and disables tap if revoked
        DispatchQueue.main.async { [weak self] in
            self?.watchdogTimer?.invalidate()
            self?.watchdogTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                guard let self else { return }
                if !AXIsProcessTrusted() {
                    self.stop()
                }
            }
        }
        return true
    }

    public func stop() {
        watchdogTimer?.invalidate()
        watchdogTimer = nil
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        runLoopSource = nil
        eventTap = nil
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // Fail open immediately if macOS ever disables the tap on timeout
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        if type == .leftMouseDown {
            lock.lock()
            var policy = _policy
            let checking = !_panic && _activeInSupportedApp
            lock.unlock()
            if checking && isSlackSendButton(event.location) {
                if let syncCheck = onSyncReturnCheck, let livePolicy = syncCheck() {
                    policy = livePolicy
                }
                if policy == .interceptPanel || policy == .interceptHardC3 {
                    let cb = onReturnIntercepted
                    DispatchQueue.main.async { cb?(policy) }
                    return nil
                }
            }
            return Unmanaged.passUnretained(event)
        }
        guard type == .keyDown else {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags

        // Global Panic: Cmd+Shift+Opt+P (keyCode 35)
        if keyCode == 35 && flags.contains([.maskCommand, .maskShift, .maskAlternate]) {
            setPanic(true)
            let cb = onPanic
            DispatchQueue.main.async { cb?() }
            return nil
        }

        // Global Office Stealth Toggle: Cmd+Shift+H (keyCode 4)
        if keyCode == 4 && flags.contains([.maskCommand, .maskShift]) && !flags.contains(.maskAlternate) {
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return nil }
            let cb = onToggleStealth
            DispatchQueue.main.async { cb?() }
            return nil
        }

        // Global Scratchpad & Second Brain: Cmd+Shift+S (keyCode 1)
        if keyCode == 1 && flags.contains([.maskCommand, .maskShift]) && !flags.contains(.maskAlternate) {
            let cb = onOpenScratchpad
            DispatchQueue.main.async { cb?() }
            return nil
        }

        // Global Read Screen Now (on-device Vision OCR): Cmd+Shift+R (keyCode 15)
        if keyCode == 15 && flags.contains([.maskCommand, .maskShift]) && !flags.contains(.maskAlternate) {
            let cb = onReadScreen
            DispatchQueue.main.async { cb?() }
            return nil
        }

        // Detect Cmd+V (keyCode 9) in supported apps so pasted text is evaluated immediately (never blocks paste!)
        if keyCode == 9 && flags.contains(.maskCommand) && !flags.contains(.maskControl) && !flags.contains(.maskAlternate) {
            lock.lock()
            let active = !_panic && _activeInSupportedApp
            lock.unlock()
            if active, let cb = onPasteDetected {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { cb() }
            }
            return Unmanaged.passUnretained(event)
        }

        // Return / Enter key (36 = Return, 76 = Numpad Enter) without Shift/Ctrl/Opt/Cmd
        guard keyCode == 36 || keyCode == 76 else {
            return Unmanaged.passUnretained(event)
        }
        let isPlainReturn = !flags.contains(.maskShift) && !flags.contains(.maskControl) && !flags.contains(.maskAlternate) && !flags.contains(.maskCommand)
        guard isPlainReturn else {
            return Unmanaged.passUnretained(event)
        }

        // Ignore synthetic events we injected ourselves
        if event.getIntegerValueField(.eventSourceUserData) == 0xC044 {
            return Unmanaged.passUnretained(event)
        }

        lock.lock()
        let panic = _panic
        var active = _activeInSupportedApp
        var policy = _policy
        let isProcessing = _isProcessingDraft
        let now = Date()
        _recentReturnTimes = _recentReturnTimes.filter { now.timeIntervalSince($0) <= 30.0 }
        let recentCount = _recentReturnTimes.count
        lock.unlock()

        if panic {
            return Unmanaged.passUnretained(event)
        }

        // 1. Synchronous send-time check (bounded 30ms AX timeout) so fast typing / immediate paste + Return
        // can NEVER outrun the debounce/polling loop or bypass Gemini verification!
        if let syncCheck = onSyncReturnCheck, let livePolicy = syncCheck() {
            policy = livePolicy
            active = true
        } else if active && isProcessing && policy == .pass {
            // Hold Return while a draft check is still in flight
            policy = .interceptPanel
        } else if active && policy == .pass && recentCount >= 2 {
            // Synchronous rapid-burst guard: 3rd+ Return within 30s is immediately held right inside the tap!
            policy = .interceptPanel
            let cb = onBurstHeld
            DispatchQueue.main.async { cb?() }
            return nil
        }

        if !active {
            return Unmanaged.passUnretained(event)
        }

        switch policy {
        case .pass:
            lock.lock()
            _recentReturnTimes.append(now)
            lock.unlock()
            let cb = onReturnPassed
            DispatchQueue.main.async { cb?() }
            return Unmanaged.passUnretained(event)

        case .holdBurstNewline:
            let cb = onBurstHeld
            DispatchQueue.main.async { cb?() }
            return nil

        case .interceptPanel, .interceptHardC3:
            let cb = onReturnIntercepted
            DispatchQueue.main.async { cb?(policy) }
            return nil
        }
    }

    /// Injects a clean Return keystroke tagged with 0xC044 (ignored by our own tap) after async AI clearance passes.
    public func postVerifiedReturn() {
        let src = CGEventSource(stateID: .hidSystemState)
        if let down = CGEvent(keyboardEventSource: src, virtualKey: 36, keyDown: true) {
            down.setIntegerValueField(.eventSourceUserData, value: 0xC044)
            down.post(tap: .cgSessionEventTap)
        }
        if let up = CGEvent(keyboardEventSource: src, virtualKey: 36, keyDown: false) {
            up.setIntegerValueField(.eventSourceUserData, value: 0xC044)
            up.post(tap: .cgSessionEventTap)
        }
    }

    private func injectShiftReturn() {
        let src = CGEventSource(stateID: .hidSystemState)
        if let down = CGEvent(keyboardEventSource: src, virtualKey: 36, keyDown: true) {
            down.flags = .maskShift
            down.setIntegerValueField(.eventSourceUserData, value: 0xC044)
            down.post(tap: .cgSessionEventTap)
        }
        if let up = CGEvent(keyboardEventSource: src, virtualKey: 36, keyDown: false) {
            up.flags = .maskShift
            up.setIntegerValueField(.eventSourceUserData, value: 0xC044)
            up.post(tap: .cgSessionEventTap)
        }
    }
}
