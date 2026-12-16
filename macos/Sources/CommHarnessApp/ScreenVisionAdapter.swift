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
    public let layout: ParsedScreenLayout
    public let messages: [WindowMessage]
    public let draftText: String
    public let ocrLatencyMs: Int
}

/// On-device screen reader using macOS ScreenCaptureKit + Apple Vision OCR (pt-BR + en-US + es-ES)
/// paired with spatial bounding-box layout parsing (ignores sidebars, extracts header/speakers/me-vs-them/draft).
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

    /// Captures a specific window (or frontmost chat/browser window if `windowID == nil`) and runs on-device Vision OCR + spatial parsing.
    public func captureAndReadWindow(
        windowID: CGWindowID? = nil,
        knownProfiles: [AudienceProfile] = []
    ) async throws -> ScreenOCRResult {
        guard isScreenRecordingGranted() else {
            throw NSError(
                domain: "CommHarness.ScreenVision",
                code: 403,
                userInfo: [NSLocalizedDescriptionKey: "Screen Recording permission is not granted yet. Click 'Open Settings' next to Screen Recording."]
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
        let appName = window.owningApplication?.applicationName ?? "App"
        let title = (window.title ?? appName).trimmingCharacters(in: .whitespacesAndNewlines)
        let platform = inferPlatform(appName: appName, title: title)

        let res = try readCGImage(
            cgImage,
            appName: appName,
            windowTitle: title.isEmpty ? appName : title,
            platform: platform,
            knownProfiles: knownProfiles,
            startedAt: start
        )
        return res
    }

    /// Runs on-device Vision OCR (pt-BR, en-US, es-ES) + Spatial Layout Parsing on any in-memory CGImage.
    public func readCGImage(
        _ cgImage: CGImage,
        appName: String,
        windowTitle: String,
        platform: ChatPlatform,
        knownProfiles: [AudienceProfile] = [],
        startedAt: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    ) throws -> ScreenOCRResult {
        let boxes = try recognizeBoxes(in: cgImage)
        let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - startedAt) * 1000).rounded())
        let layout = ScreenLayoutParser.parse(
            boxes: boxes,
            platform: platform,
            windowTitle: windowTitle,
            knownProfiles: knownProfiles
        )
        return ScreenOCRResult(
            appName: appName,
            windowTitle: layout.detectedRoomTitle,
            platform: platform,
            rawText: boxes.map(\.text).joined(separator: "\n"),
            layout: layout,
            messages: layout.messages,
            draftText: layout.draftText,
            ocrLatencyMs: elapsedMs
        )
    }

    private func recognizeBoxes(in image: CGImage) throws -> [OCRBox] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["pt-BR", "en-US", "es-ES"]
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])

        guard let observations = request.results else { return [] }
        return observations.compactMap { obs in
            guard let text = obs.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return nil }
            let rect = obs.boundingBox
            return OCRBox(
                text: text,
                x: Double(rect.origin.x),
                y: Double(rect.origin.y),
                width: Double(rect.size.width),
                height: Double(rect.size.height)
            )
        }
    }

    private func inferPlatform(appName: String, title: String) -> ChatPlatform {
        let combined = "\(appName) \(title)".lowercased()
        if combined.contains("slack") { return .slack }
        if combined.contains("telegram") { return .telegram }
        if combined.contains("whatsapp") { return .whatsapp }
        if combined.contains("discord") { return .discord }
        return .other
    }
}
