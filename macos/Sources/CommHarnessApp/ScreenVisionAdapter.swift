import AppKit
import CommHarnessCore
import CoreGraphics
import Foundation
@preconcurrency import ScreenCaptureKit
import Vision

public struct CapturableWindowInfo: Identifiable, Sendable, Equatable {
    public let id: CGWindowID
    public let appName: String
    public let bundleId: String
    public let title: String
}

public struct ScreenOCRResult: Sendable {
    public let appName: String
    public let windowTitle: String
    public let platform: ChatPlatform
    public let rawText: String
    public let messages: [WindowMessage]
    public let ocrLatencyMs: Int
}

/// On-device screen reader using macOS ScreenCaptureKit + Apple Vision OCR (pt-BR + en-US).
/// Pixels stay strictly in RAM and are discarded immediately after OCR; nothing is saved to disk or sent to cloud.
public final class ScreenVisionAdapter: @unchecked Sendable {
    public init() {}

    public func isScreenRecordingGranted() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    public func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Lists visible user windows (prioritizing chat apps & browsers).
    public func listCapturableWindows() async -> [CapturableWindowInfo] {
        guard isScreenRecordingGranted() else { return [] }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let myPID = ProcessInfo.processInfo.processIdentifier
            let priorityApps = ["slack", "telegram", "whatsapp", "discord", "chrome", "arc", "safari", "brave", "firefox", "messages"]

            let filtered = content.windows.compactMap { win -> CapturableWindowInfo? in
                guard let app = win.owningApplication,
                      app.processID != myPID,
                      win.frame.width >= 260,
                      win.frame.height >= 200 else { return nil }
                let title = (win.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let appName = app.applicationName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !appName.isEmpty else { return nil }
                return CapturableWindowInfo(
                    id: win.windowID,
                    appName: appName,
                    bundleId: app.bundleIdentifier,
                    title: title.isEmpty ? appName : title
                )
            }

            return filtered.sorted { a, b in
                let aPri = priorityApps.contains(where: { a.appName.lowercased().contains($0) })
                let bPri = priorityApps.contains(where: { b.appName.lowercased().contains($0) })
                if aPri != bPri { return aPri }
                return a.appName.localizedCaseInsensitiveCompare(b.appName) == .orderedAscending
            }
        } catch {
            return []
        }
    }

    /// Captures a specific window (or the first visible chat/browser window if `windowID == nil`) and runs on-device Apple Vision OCR.
    public func captureAndReadWindow(windowID: CGWindowID? = nil) async throws -> ScreenOCRResult {
        guard isScreenRecordingGranted() else {
            throw NSError(
                domain: "CommHarness.ScreenVision",
                code: 403,
                userInfo: [NSLocalizedDescriptionKey: "Screen Recording permission is not granted yet. Click 'Open Screen Recording Settings' in Settings."]
            )
        }

        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let myPID = ProcessInfo.processInfo.processIdentifier

        let target: SCWindow?
        if let windowID {
            target = content.windows.first(where: { $0.windowID == windowID })
        } else {
            let priorityApps = ["slack", "telegram", "whatsapp", "discord", "chrome", "arc", "safari"]
            target = content.windows.first(where: { win in
                guard let app = win.owningApplication, app.processID != myPID, win.frame.width >= 300, win.frame.height >= 250 else { return false }
                return priorityApps.contains(where: { app.applicationName.lowercased().contains($0) })
            }) ?? content.windows.first(where: { win in
                guard let app = win.owningApplication, app.processID != myPID else { return false }
                return win.frame.width >= 300 && win.frame.height >= 250
            })
        }

        guard let window = target else {
            throw NSError(
                domain: "CommHarness.ScreenVision",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "No visible chat or browser window found to read."]
            )
        }

        let filter = SCContentFilter(desktopIndependentWindow: window)
        let cfg = SCStreamConfiguration()
        cfg.width = Int(min(max(window.frame.width * 2, 800), 2560))
        cfg.height = Int(min(max(window.frame.height * 2, 600), 1800))
        cfg.showsCursor = false

        let start = CFAbsoluteTimeGetCurrent()
        let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        let lines = try recognizeText(in: cgImage)
        let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded())

        let appName = window.owningApplication?.applicationName ?? "App"
        let title = (window.title ?? appName).trimmingCharacters(in: .whitespacesAndNewlines)
        let platform = inferPlatform(appName: appName, title: title)
        let parsedMessages = parseChatLines(lines)

        return ScreenOCRResult(
            appName: appName,
            windowTitle: title.isEmpty ? appName : title,
            platform: platform,
            rawText: lines.joined(separator: "\n"),
            messages: parsedMessages,
            ocrLatencyMs: elapsedMs
        )
    }

    private func recognizeText(in image: CGImage) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["pt-BR", "en-US"]
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])

        guard let observations = request.results else { return [] }
        // Vision coordinates have origin at bottom-left; sort top-to-bottom (higher Y first), then left-to-right
        let sorted = observations.sorted { a, b in
            let dy = abs(a.boundingBox.midY - b.boundingBox.midY)
            if dy > 0.012 {
                return a.boundingBox.midY > b.boundingBox.midY
            }
            return a.boundingBox.minX < b.boundingBox.minX
        }

        return sorted.compactMap { obs in
            obs.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { $0.count >= 2 }
    }

    private func inferPlatform(appName: String, title: String) -> ChatPlatform {
        let combined = "\(appName) \(title)".lowercased()
        if combined.contains("slack") { return .slack }
        if combined.contains("telegram") { return .telegram }
        if combined.contains("whatsapp") { return .whatsapp }
        if combined.contains("discord") { return .discord }
        return .other
    }

    /// Filters obvious UI chrome noise and turns visible OCR lines into recent WindowMessage entries.
    private func parseChatLines(_ lines: [String]) -> [WindowMessage] {
        let chromeNoise: Set<String> = [
            "search", "threads", "huddles", "drafts & sent", "channels", "direct messages",
            "type a message", "write a message", "message", "reply", "edit", "delete"
        ]
        let cleaned = lines.filter { line in
            let lower = line.lowercased()
            if chromeNoise.contains(lower) { return false }
            if line.count < 4 { return false }
            // Skip pure timestamps like "22:14" or "10:05 AM"
            if line.range(of: #"^\d{1,2}:\d{2}(\s?[APap][Mm])?$"#, options: .regularExpression) != nil {
                return false
            }
            return true
        }

        // Take the bottom-most visible lines (most recent messages in chat UIs)
        return cleaned.suffix(10).map { line in
            WindowMessage(who: "them", text: String(line.prefix(240)))
        }
    }
}
