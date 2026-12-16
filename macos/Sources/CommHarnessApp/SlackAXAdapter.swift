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
    public let editorKey: String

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

    @MainActor
    public func composerFrame() -> CGRect? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              Self.supportedBundles[app.bundleIdentifier ?? ""] != nil,
              let rawFocused = focusedElement(of: AXUIElementCreateApplication(app.processIdentifier)),
              let field = resolveComposerElement(from: rawFocused),
              let top = NSScreen.screens.first?.frame.maxY else { return nil }
        var raw: CFTypeRef?
        var rect = CGRect.zero
        guard AXUIElementCopyAttributeValue(field, "AXFrame" as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXValueGetTypeID(),
              AXValueGetValue(raw as! AXValue, .cgRect, &rect) else { return nil }
        rect.origin.y = top - rect.maxY
        return rect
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
        guard let field = focusedEditor(appElement) else { return nil }
        let draft = readFocusedInputText(field) ?? ""
        let rows = readVisibleMessageRows(appElement: appElement, excludingDraft: draft)
        return AXSnapshot(
            bundleId: bundleId,
            platform: platform,
            windowTitle: windowTitle,
            draftText: draft,
            recentRows: rows,
            timestamp: Date(),
            editorKey: editorKey(field, title: windowTitle)
        )
    }

    /// Replaces the text in the currently focused Slack/Discord composer without sending.
    /// Verifies target app, focused AXTextArea, and optional expectedOriginal before writing to prevent wrong-window edits.
    @MainActor
    public func replaceFocusedDraft(with newText: String, expectedOriginal: String? = nil) -> Bool {
        guard isAccessibilityGranted(prompt: false) else { return false }
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              let bundleId = frontApp.bundleIdentifier,
              Self.supportedBundles[bundleId] != nil else {
            return false
        }

        let appElement = AXUIElementCreateApplication(frontApp.processIdentifier)
        guard let rawFocused = focusedElement(of: appElement),
              let focused = resolveComposerElement(from: rawFocused) else {
            return false
        }

        if let expectedOriginal {
            let liveText = (readFocusedInputText(focused) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if liveText != expectedOriginal.trimmingCharacters(in: .whitespacesAndNewlines) {
                return false
            }
        }

        let status = AXUIElementSetAttributeValue(focused, kAXValueAttribute as CFString, newText as CFTypeRef)
        if status == .success,
           let verify = readStringAttribute(focused, attribute: kAXValueAttribute as CFString),
           verify == newText {
            return true
        }

        // Verified Electron fallback (Slack Desktop contenteditable often rejects direct AXValue writes):
        // Marks pasteboard transient+concealed so clipboard managers ignore it, and always restores/clears afterward.
        let pasteboard = NSPasteboard.general
        let previousString = pasteboard.string(forType: .string)
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(newText, forType: .string)
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        pasteboard.writeObjects([item])
        let expectedChangeCount = pasteboard.changeCount
        sendKeyStroke(keyCode: 0, flags: .maskCommand)  // Cmd+A
        sendKeyStroke(keyCode: 9, flags: .maskCommand)  // Cmd+V
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            guard pasteboard.changeCount == expectedChangeCount else { return }
            pasteboard.clearContents()
            if let previousString {
                pasteboard.setString(previousString, forType: .string)
            }
        }
        return true
    }

    /// Fast (< 30ms timeout) synchronous live draft read for Return-key interception in Slack/Discord.
    public func readLiveDraftFast(timeoutSeconds: Float = 0.03) -> (text: String, key: String)? {
        guard isAccessibilityGranted(prompt: false),
              let frontApp = NSWorkspace.shared.frontmostApplication,
              let bundleId = frontApp.bundleIdentifier,
              Self.supportedBundles[bundleId] != nil else {
            return nil
        }
        let appElement = AXUIElementCreateApplication(frontApp.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, timeoutSeconds)
        guard let field = focusedEditor(appElement), let title = readFocusedWindowTitle(appElement: appElement) else { return nil }
        return (readFocusedInputText(field) ?? "", editorKey(field, title: title))
    }

    private func focusedEditor(_ app: AXUIElement) -> AXUIElement? {
        guard let raw = focusedElement(of: app) else { return nil }
        return resolveComposerElement(from: raw)
    }

    private func editorKey(_ field: AXUIElement, title: String) -> String {
        let label = readStringAttribute(field, attribute: kAXDescriptionAttribute as CFString) ?? ""
        return "\(title)::\(CFHash(field))::\(label)"
    }

    /// Walks up to 3 parent levels in Electron/Chromium AX trees so pasting into a nested
    /// `<p>` (`AXGroup`) or `AXStaticText` inside Slack's `.ql-editor` still resolves the outer `AXTextArea` composer.
    private func resolveComposerElement(from focused: AXUIElement) -> AXUIElement? {
        var cur: AXUIElement? = focused

        for _ in 0..<4 {
            guard let el = cur else { break }
            let role = readStringAttribute(el, attribute: kAXRoleAttribute as CFString) ?? ""
            if role == "AXTextArea" || role == "AXTextField" {
                guard role == "AXTextArea", !isSearchField(el) else { return nil }
                return el
            }
            var parentRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXParentAttribute as CFString, &parentRef) == .success,
               let parentRef {
                cur = (parentRef as! AXUIElement)
            } else {
                break
            }
        }
        return nil
    }

    private func isSearchField(_ element: AXUIElement) -> Bool {
        let desc = (readStringAttribute(element, attribute: kAXDescriptionAttribute as CFString) ?? "").lowercased()
        let placeholder = (readStringAttribute(element, attribute: "AXPlaceholderValue" as CFString) ?? "").lowercased()
        let combined = desc + " " + placeholder + " " + (readStringAttribute(element, attribute: kAXSubroleAttribute as CFString) ?? "").lowercased()
        if ["secure", "password", "senha", "contraseña", "otp", "one-time", "verification code", "código de verificação"].contains(where: combined.contains) { return true }
        return combined.contains("search") || combined.contains("pesquisar") || combined.contains("buscar") || combined.contains("encontrar")
    }

    private func isExcludedAXField(_ element: AXUIElement) -> Bool {
        let role = (readStringAttribute(element, attribute: kAXRoleAttribute as CFString) ?? "")
        let subrole = (readStringAttribute(element, attribute: kAXSubroleAttribute as CFString) ?? "").lowercased()
        let roleDesc = (readStringAttribute(element, attribute: kAXRoleDescriptionAttribute as CFString) ?? "").lowercased()
        let isTextLike = role == "AXTextArea" || role == "AXTextField" || role == "AXComboBox"
            || (role == "AXGroup" && (roleDesc.contains("text") || roleDesc.contains("edit") || subrole.contains("text")))
            || role == "AXStaticText"
        if !isTextLike { return true }
        return isSearchField(element)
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

    private func readFocusedInputText(_ focused: AXUIElement) -> String? {
        let placeholder = (readStringAttribute(focused, attribute: "AXPlaceholderValue" as CFString) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let value = (readStringAttribute(focused, attribute: kAXValueAttribute as CFString) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let direct = value == placeholder ? "" : value

        // Electron / Slack Quill (.ql-editor) often nests text 2-3 levels deep:
        // AXTextArea -> AXGroup (<p>) -> AXStaticText
        var parts: [String] = []
        func collect(_ el: AXUIElement, depth: Int) {
            if depth > 4 || parts.count >= 20 { return }
            let role = readStringAttribute(el, attribute: kAXRoleAttribute as CFString) ?? ""
            if role == (kAXStaticTextRole as String) {
                if let t = readStringAttribute(el, attribute: kAXValueAttribute as CFString)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !t.isEmpty, t != placeholder {
                    parts.append(t)
                }
                return
            }
            var childrenRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenRef) == .success,
               let children = childrenRef as? [AXUIElement] {
                for child in children.prefix(24) {
                    collect(child, depth: depth + 1)
                }
            }
        }
        collect(focused, depth: 0)
        let joined = parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if direct.isEmpty { return joined.isEmpty ? nil : joined }
        if parts.count > 1 && joined.count > direct.count { return joined }
        return joined.hasPrefix(direct + "\n") ? joined : direct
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
