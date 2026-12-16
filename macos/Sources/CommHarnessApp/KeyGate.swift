import AppKit
import ApplicationServices
import CommHarnessCore
import Foundation

/// Fail-open keyboard gate using CGEventTap.
/// Invariants:
/// - Callback does zero I/O and returns immediately (< 1ms).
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

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var watchdogTimer: Timer?

    public var onToggleStealth: (@Sendable () -> Void)?
    public var onOpenScratchpad: (@Sendable () -> Void)?
    public var onReadScreen: (@Sendable () -> Void)?
    public var onPanic: (@Sendable () -> Void)?
    public var onBurstHeld: (@Sendable () -> Void)?
    public var onReturnIntercepted: (@Sendable (ReturnPolicy) -> Void)?
    public var onReturnPassed: (@Sendable () -> Void)?

    public init() {}

    public func updateState(policy: ReturnPolicy, activeInSupportedApp: Bool) {
        lock.lock()
        _policy = policy
        _activeInSupportedApp = activeInSupportedApp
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

        let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue)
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
        let active = _activeInSupportedApp
        let policy = _policy
        let lastBurstReturn = _lastBurstReturnTime
        lock.unlock()

        if panic || !active {
            return Unmanaged.passUnretained(event)
        }

        switch policy {
        case .pass:
            let cb = onReturnPassed
            DispatchQueue.main.async { cb?() }
            return Unmanaged.passUnretained(event)

        case .holdBurstNewline:
            let now = Date()
            // Double-Return within 700ms sends the combined block!
            if now.timeIntervalSince(lastBurstReturn) <= 0.7 {
                lock.lock()
                _lastBurstReturnTime = .distantPast
                _policy = .pass
                lock.unlock()
                let cb = onReturnPassed
                DispatchQueue.main.async { cb?() }
                return Unmanaged.passUnretained(event)
            }
            lock.lock()
            _lastBurstReturnTime = now
            lock.unlock()
            injectShiftReturn()
            let cb = onBurstHeld
            DispatchQueue.main.async { cb?() }
            return nil

        case .interceptPanel, .interceptHardC3:
            let cb = onReturnIntercepted
            DispatchQueue.main.async { cb?(policy) }
            return nil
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
