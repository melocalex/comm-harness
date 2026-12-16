import AppKit
import CoreGraphics
import Vision
import XCTest
@testable import CommHarnessCore

final class ScreenAndTrilingualTests: XCTestCase {
    /// Renders a synthetic chat screenshot into an in-memory CGImage using AppKit/CoreGraphics
    /// and runs real on-device Apple Vision OCR (pt-BR, en-US, es-ES).
    private func renderSyntheticScreen(
        width: Int = 1200,
        height: Int = 800,
        drawItems: [(text: String, x: CGFloat, yTop: CGFloat, size: CGFloat, bold: Bool)]
    ) throws -> [OCRBox] {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(white: 0.12, alpha: 1.0).setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height)).fill()

        for item in drawItems {
            let font = item.bold ? NSFont.boldSystemFont(ofSize: item.size) : NSFont.systemFont(ofSize: item.size)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.white
            ]
            // Convert yTop (top-down 0..height) into AppKit bottom-up coordinate
            let yBottom = CGFloat(height) - item.yTop - item.size
            (item.text as NSString).draw(at: NSPoint(x: item.x, y: yBottom), withAttributes: attrs)
        }
        NSGraphicsContext.restoreGraphicsState()

        guard let cgImage = rep.cgImage else {
            throw NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to build CGImage"])
        }

        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.recognitionLanguages = ["pt-BR", "en-US", "es-ES"]
        req.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([req])

        return (req.results ?? []).compactMap { obs in
            guard let text = obs.topCandidates(1).first?.string else { return nil }
            let r = obs.boundingBox
            return OCRBox(text: text, x: Double(r.origin.x), y: Double(r.origin.y), width: Double(r.size.width), height: Double(r.size.height))
        }
    }

    func testRealVisionOCRSlackLayoutIgnoresSidebarMatchesBossAndReadsDraft() throws {
        let boxes = try renderSyntheticScreen(drawItems: [
            // Left sidebar noise (x < 240)
            ("#general", 24, 150, 18, false),
            ("#random", 24, 200, 18, false),
            ("#design-sync", 24, 250, 18, false),
            // Top header (yTop < 100 -> Vision y > 0.87)
            ("#client-delivery", 340, 38, 24, true),
            // Main Slack chat pane
            ("Sarah Chen 10:43 AM", 340, 180, 19, true),
            ("I need an answer now, can you commit before EOD?", 340, 220, 20, false),
            ("Alex 10:45 AM", 340, 310, 19, true),
            ("Still checking QA retries right now.", 340, 350, 20, false),
            // Bottom composer draft (yTop > 700 -> Vision y < 0.14)
            ("Fine I will guarantee it tomorrow morning", 340, 728, 20, false)
        ])

        let boss = AudienceProfile(
            key: "org:acme:sarah-chen",
            displayName: "Sarah Chen",
            domain: .workInternal,
            powerDynamic: .upward,
            source: .user,
            confidence: 1.0
        )

        let layout = ScreenLayoutParser.parse(
            boxes: boxes,
            platform: .slack,
            windowTitle: "Slack",
            knownProfiles: [boss]
        )

        XCTAssertGreaterThanOrEqual(layout.ignoredSidebarCount, 2, "Expected left sidebar channels to be ignored")
        XCTAssertTrue(layout.detectedRoomTitle.lowercased().contains("client-delivery"))
        XCTAssertTrue(layout.matchedPeople.contains(where: { $0.displayName == "Sarah Chen" }), "Expected Boss from People Map to be matched")
        XCTAssertTrue(layout.messages.contains(where: { $0.who == "them" && ($0.sender?.contains("Sarah") ?? false) }))
        XCTAssertTrue(layout.messages.contains(where: { $0.who == "me" }))
        XCTAssertFalse(layout.messages.contains(where: { $0.text.contains("#random") }))
        XCTAssertTrue(layout.draftText.lowercased().contains("guarantee"))
    }

    func testRealVisionOCRTelegramSpanishBubblesAndDecisionPressure() async throws {
        let boxes = try renderSyntheticScreen(drawItems: [
            // Left sidebar chats
            ("Familia", 24, 160, 18, false),
            ("Amigos", 24, 210, 18, false),
            ("Mateo Ruiz", 24, 260, 18, true),
            // Top header
            ("Mateo Ruiz", 340, 38, 24, true),
            // Left incoming bubble (them)
            ("Necesito saber ahora, cerramos hoy?", 340, 200, 20, false),
            // Right outgoing bubble (me, x > 740)
            ("Todavía me falta revisar costos", 760, 310, 20, false),
            // Bottom composer draft
            ("Trato hecho, te lo garantizo hoy mismo", 340, 728, 20, false)
        ])

        let layout = ScreenLayoutParser.parse(
            boxes: boxes,
            platform: .telegram,
            windowTitle: "Telegram"
        )

        XCTAssertGreaterThanOrEqual(layout.ignoredSidebarCount, 2)
        XCTAssertTrue(layout.detectedRoomTitle.lowercased().contains("mateo"))
        XCTAssertTrue(layout.messages.contains(where: { $0.who == "them" && $0.text.lowercased().contains("necesito") }))
        XCTAssertTrue(layout.messages.contains(where: { $0.who == "me" && $0.text.lowercased().contains("revisar") }))

        // Feed real Vision OCR output directly into HarnessEngine -> Spanish decision pressure & buy-time reply
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ch-es-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ConfigStore(configDirectory: dir.appendingPathComponent("cfg"))
        let vault = SecondBrainVault(vaultPath: dir.appendingPathComponent("vault").path)
        let engine = HarnessEngine(configStore: store, vault: vault)

        let conv = ConversationRef(platform: .telegram, workspace: "tg", conversationId: "mateo", title: layout.detectedRoomTitle, kind: .dm)
        let decision = await engine.evaluate(EvaluateRequest(
            conversation: conv,
            draft: layout.draftText,
            window: layout.messages,
            useLLM: false,
            localTimeISO: "2026-12-15T15:00:00Z"
        ))

        XCTAssertEqual(decision.action, .offerWaitDecision)
        XCTAssertTrue(decision.decisionSupport?.detected == true)
        XCTAssertTrue(decision.decisionSupport?.waitReplyOption.lowercased().contains("calma") == true)
    }

    func testTrilingualLanguageDetectionAndSpanishAntiRoboticValidator() {
        XCTAssertEqual(StealthCopy.detectLanguage("Não sei se consigo fechar hoje, deixa eu ver amanhã"), "pt")
        XCTAssertEqual(StealthCopy.detectLanguage("Necesito revisar esto hoy y te confirmo mañana, gracias"), "es")
        XCTAssertEqual(StealthCopy.detectLanguage("Let me check the deployment logs and get back to you"), "en")

        let spanishRobotic = "Entiendo tu frustración. Quedo a tu entera disposición para cualquier duda. Espero que esto te ayude."
        let bad = RewriteValidator.validate(original: "esto no tiene sentido hoy", rewritten: spanishRobotic, mode: "minimal_edit")
        XCTAssertFalse(bad.passed)
        XCTAssertTrue(bad.reasons.contains(where: { $0.hasPrefix("robotic_cliche:") }))

        let spanishHuman = "esto todavía no me cuadra, revisemos el detalle"
        let good = RewriteValidator.validate(original: "esto no tiene sentido hoy", rewritten: spanishHuman, mode: "minimal_edit")
        XCTAssertTrue(good.passed)
    }
}
