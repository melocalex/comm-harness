import AppKit
import ApplicationServices
import CommHarnessCore
import Foundation

public struct AXSnapshot: Sendable, Equatable {
    public let bundleId: String
    public let platform: ChatPlatform
    public let windowTitle: String
    public let draftText: String
    public let recentRows: [WindowMessage]
    public let timestamp: Date

    public func toConversationRef() -> ConversationRef {
        // Slack window title typically looks like "#channel - Workspace - Slack" or "Name (DM) - Workspace - Slack"
        let cleaned = windowTitle
            .replacingOccurrences(of: " - Slack", with: "")
            .replacingOccurrences(of: " — Slack", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = cleaned.components(separatedBy: " - ")
        let channelPart = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? cleaned
        let workspacePart = parts.count >= 2 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : nil
        let kind: ChatKind = channelPart.hasPrefix("#") ? .channel : .dm
        let convId = "\(workspacePart ?? "default")::\(channelPart)".lowercased()

        return ConversationRef(
            platform: platform,
            workspace: workspacePart,
            conversationId: convId,
            title: channelPart.isEmpty ? "Slack" : channelPart,
            kind: kind,
            keyStrength: .title
        )
    }
}

/// Native macOS Accessibility adapter for Slack Desktop & Discord Desktop.
/// Gracefully degrades to no-op if Accessibility permission is not granted.
public final class SlackAXAdapter: @unchecked Sendable {
    public static let supportedBundles: [String: ChatPlatform] = [
        "com.tinyspeck.slackmacgap": .slack,
        "com.hnc.Discord": .discord
    ]

    public init() {}

    public func isAccessibilityGranted(prompt: Bool = false) -> Bool {
        if prompt {
            let key = "AXTrustedCheckOptionPrompt" as CFString
            let opts = [key: true] as CFDictionary
            return AXIsProcessTrustedWithOptions(opts)
        }
        return AXIsProcessTrusted()
    }

    public func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    public func captureFocusedSnapshot() -> AXSnapshot? {
        guard isAccessibilityGranted(prompt: false) else { return nil }
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              let bundleId = frontApp.bundleIdentifier,
              let platform = Self.supportedBundles[bundleId] else {
            return nil
        }

        let appElement = AXUIElementCreateApplication(frontApp.processIdentifier)

        // Ensure Electron apps expose their AX tree when inspected
        AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)

        let windowTitle = readFocusedWindowTitle(appElement: appElement) ?? frontApp.localizedName ?? "Chat"
        let draft = readFocusedInputText(appElement: appElement) ?? ""
        let rows = readVisibleMessageRows(appElement: appElement, excludingDraft: draft)
        return AXSnapshot(
            bundleId: bundleId,
            platform: platform,
            windowTitle: windowTitle,
            draftText: draft,
            recentRows: rows,
            timestamp: Date()
        )
    }

    /// Replaces the text in the currently focused Slack/Discord composer without sending.
    /// Saves & restores clipboard when falling back to select-all + paste.
    @MainActor
    public func replaceFocusedDraft(with newText: String) -> Bool {
        guard isAccessibilityGranted(prompt: false) else { return false }
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              let bundleId = frontApp.bundleIdentifier,
              Self.supportedBundles[bundleId] != nil else {
            return false
        }

        let appElement = AXUIElementCreateApplication(frontApp.processIdentifier)
        if let focused = focusedElement(of: appElement) {
            let status = AXUIElementSetAttributeValue(focused, kAXValueAttribute as CFString, newText as CFTypeRef)
            if status == .success {
                if let verify = readStringAttribute(focused, attribute: kAXValueAttribute as CFString), verify == newText {
                    return true
                }
            }
        }

        // Safe clipboard fallback: snapshot -> Cmd+A -> Cmd+V -> restore clipboard after 250ms
        let pasteboard = NSPasteboard.general
        let previousString = pasteboard.string(forType: .string)
        pasteboard.clearContents()
        pasteboard.setString(newText, forType: .string)

        sendKeyStroke(keyCode: 0, flags: .maskCommand)  // Cmd+A
        sendKeyStroke(keyCode: 9, flags: .maskCommand)  // Cmd+V

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if let previousString {
                pasteboard.clearContents()
                pasteboard.setString(previousString, forType: .string)
            }
        }
        return true
    }

    private func readFocusedWindowTitle(appElement: AXUIElement) -> String? {
        var windowRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &windowRef) == .success,
              let windowRef else { return nil }
        let windowEl = windowRef as! AXUIElement
        return readStringAttribute(windowEl, attribute: kAXTitleAttribute as CFString)
    }

    private func focusedElement(of appElement: AXUIElement) -> AXUIElement? {
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedRef else { return nil }
        return (focusedRef as! AXUIElement)
    }

    private func readFocusedInputText(appElement: AXUIElement) -> String? {
        guard let focused = focusedElement(of: appElement) else { return nil }
        if let val = readStringAttribute(focused, attribute: kAXValueAttribute as CFString), !val.isEmpty {
            return val
        }
        // Some Electron/Slack rich text editors expose text on child static text nodes
        var childrenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(focused, kAXChildrenAttribute as CFString, &childrenRef) == .success,
           let children = childrenRef as? [AXUIElement] {
            let joined = children.compactMap { readStringAttribute($0, attribute: kAXValueAttribute as CFString) }
                .joined(separator: "\n")
            if !joined.isEmpty { return joined }
        }
        return nil
    }

    private func readStringAttribute(_ element: AXUIElement, attribute: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        return value as? String
    }

    /// Walks the focused Slack/Discord AX window (bounded depth & node budget) to extract recent visible message rows.
    private func readVisibleMessageRows(appElement: AXUIElement, excludingDraft draft: String) -> [WindowMessage] {
        var windowRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &windowRef) == .success,
              let windowRef else { return [] }
        let root = windowRef as! AXUIElement

        var collected: [String] = []
        var visited = 0
        let maxNodes = 220

        func walk(_ el: AXUIElement, depth: Int) {
            if depth > 9 || visited >= maxNodes || collected.count >= 40 { return }
            visited += 1

            let role = readStringAttribute(el, attribute: kAXRoleAttribute as CFString) ?? ""
            if role == (kAXStaticTextRole as String) {
                if let text = readStringAttribute(el, attribute: kAXValueAttribute as CFString)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   text.count >= 12,
                   text.count <= 300,
                   text != draft {
                    collected.append(text)
                }
                return
            }

            var childrenRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenRef) == .success,
               let children = childrenRef as? [AXUIElement] {
                for child in children.prefix(24) {
                    walk(child, depth: depth + 1)
                    if visited >= maxNodes { break }
                }
            }
        }

        walk(root, depth: 0)
        // Deduplicate while keeping order, take last 6 visible lines
        var seen = Set<String>()
        let unique = collected.filter { seen.insert($0).inserted }
        return unique.suffix(6).map { WindowMessage(who: "them", text: $0) }
    }

    private func sendKeyStroke(keyCode: CGKeyCode, flags: CGEventFlags) {
        let src = CGEventSource(stateID: .hidSystemState)
        if let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true) {
            down.flags = flags
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false) {
            up.flags = flags
            up.post(tap: .cghidEventTap)
        }
    }
}
