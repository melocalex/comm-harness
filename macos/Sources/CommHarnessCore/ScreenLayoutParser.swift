import Foundation

/// Normalized Vision-style OCR bounding box (origin bottom-left: x 0..1 left-to-right, y 0..1 bottom-to-top).
public struct OCRBox: Codable, Sendable, Equatable {
    public var text: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(text: String, x: Double, y: Double, width: Double, height: Double) {
        self.text = text
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var midX: Double { x + width / 2.0 }
    public var midY: Double { y + height / 2.0 }
    public var maxX: Double { x + width }
}

public enum OCRZoneKind: String, Codable, Sendable {
    case sidebar
    case header
    case them
    case me
    case draft
    case ignored
}

public struct OCRDebugRegion: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(zone.rawValue)-\(Int(box.x * 1000))-\(Int(box.y * 1000))-\(box.text.prefix(12))" }
    public var box: OCRBox
    public var zone: OCRZoneKind
    public var speaker: String?

    public init(box: OCRBox, zone: OCRZoneKind, speaker: String? = nil) {
        self.box = box
        self.zone = zone
        self.speaker = speaker
    }
}

public struct ParsedScreenLayout: Codable, Sendable, Equatable {
    public var platform: ChatPlatform
    public var detectedRoomTitle: String
    public var messages: [WindowMessage]
    public var draftText: String
    public var ignoredSidebarCount: Int
    public var sidebarCutoffX: Double
    public var matchedPeople: [AudienceProfile]
    public var debugRegions: [OCRDebugRegion]

    public init(
        platform: ChatPlatform,
        detectedRoomTitle: String,
        messages: [WindowMessage],
        draftText: String,
        ignoredSidebarCount: Int,
        sidebarCutoffX: Double,
        matchedPeople: [AudienceProfile],
        debugRegions: [OCRDebugRegion]
    ) {
        self.platform = platform
        self.detectedRoomTitle = detectedRoomTitle
        self.messages = messages
        self.draftText = draftText
        self.ignoredSidebarCount = ignoredSidebarCount
        self.sidebarCutoffX = sidebarCutoffX
        self.matchedPeople = matchedPeople
        self.debugRegions = debugRegions
    }
}

/// Pure spatial parser turning Apple Vision OCR bounding boxes into structured chat context:
/// ignores channel sidebars, extracts header/room title, distinguishes me vs them & speaker names,
/// extracts active composer draft, and matches speakers against your People & Teams Map.
public enum ScreenLayoutParser {
    private static let composerPlaceholders: [String] = [
        "message #", "write a message", "type a message", "send a message",
        "escreva uma mensagem", "digite uma mensagem", "mensagem para",
        "escribe un mensaje", "escribir un mensaje", "enviar mensaje"
    ]

    private static let uiChromeNoise: Set<String> = [
        "search", "buscar", "pesquisar", "threads", "huddles", "drafts & sent",
        "channels", "canais", "canales", "direct messages", "mensagens diretas",
        "reply", "responder", "edit", "editar", "delete", "apagar", "eliminar",
        "send", "enviar", "online", "typing...", "digitando...", "escribiendo...",
        "new messages", "novas mensagens", "mensagens não lidas", "menções não lidas"
    ]

    public static func parse(
        boxes: [OCRBox],
        platform: ChatPlatform,
        windowTitle: String,
        knownProfiles: [AudienceProfile] = [],
        selfAliases: [String] = ["alex", "you", "me", "você", "voce", "eu", "tú", "tu", "yo"]
    ) -> ParsedScreenLayout {
        let sorted = boxes
            .map { OCRBox(text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines), x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
            .filter { $0.text.count >= 2 }
            .sorted { a, b in
                if abs(a.midY - b.midY) > 0.015 {
                    return a.midY > b.midY // top-to-bottom in Vision coords
                }
                return a.x < b.x
            }

        // Detect whether a left sidebar is present (Slack/Telegram/WhatsApp desktop layouts)
        let sidebarCandidates = sorted.filter { $0.x < 0.21 && $0.maxX < 0.27 && $0.midY > 0.14 && $0.midY < 0.90 }
        let mainPaneCandidates = sorted.filter { $0.x >= 0.25 && $0.midY > 0.14 && $0.midY < 0.90 }
        let hasSidebar = sidebarCandidates.count >= 2 && !mainPaneCandidates.isEmpty
        let sidebarCutoffX: Double = hasSidebar ? 0.24 : 0.0

        var debugRegions: [OCRDebugRegion] = []
        var ignoredSidebarCount = 0
        var headerBoxes: [OCRBox] = []
        var chatBoxes: [OCRBox] = []
        var draftBoxes: [OCRBox] = []

        // Slack's global search bar and sticky admin banners sit above/below the real
        // conversation. Anchor composer detection on the app's own placeholder instead
        // of assuming the lowest OCR line is the draft.
        let composerAnchor = sorted.first(where: { box in
            guard box.x > 0.38, box.midY < 0.45 else { return false }
            let norm = SecondBrainRAG.normalize(box.text)
            return composerPlaceholders.contains(where: { norm.hasPrefix(SecondBrainRAG.normalize($0)) })
        })

        for box in sorted {
            if hasSidebar && box.maxX <= sidebarCutoffX + 0.03 {
                ignoredSidebarCount += 1
                debugRegions.append(OCRDebugRegion(box: box, zone: .sidebar))
                continue
            }

            if box.midY >= 0.86 {
                headerBoxes.append(box)
                debugRegions.append(OCRDebugRegion(box: box, zone: .header))
            } else if box.midY <= 0.15 || (composerAnchor != nil && box.x > sidebarCutoffX + 0.12 && abs(box.midY - composerAnchor!.midY) <= 0.12) {
                let norm = SecondBrainRAG.normalize(box.text)
                let isPlaceholder = composerPlaceholders.contains(where: { norm.hasPrefix(SecondBrainRAG.normalize($0)) })
                let isNoise = isChromeNoise(norm)
                if isPlaceholder || isNoise {
                    debugRegions.append(OCRDebugRegion(box: box, zone: .ignored))
                } else {
                    draftBoxes.append(box)
                    debugRegions.append(OCRDebugRegion(box: box, zone: .draft))
                }
            } else if box.midY <= 0.35 {
                let norm = SecondBrainRAG.normalize(box.text)
                if isChromeNoise(norm) {
                    debugRegions.append(OCRDebugRegion(box: box, zone: .ignored))
                } else {
                    chatBoxes.append(box)
                }
            } else {
                chatBoxes.append(box)
            }
        }

        // Extract room title from top header (preferring leftmost meaningful line in main pane)
        let meaningfulHeaders = headerBoxes
            .filter { $0.x > sidebarCutoffX + 0.03 && !isChromeNoise(SecondBrainRAG.normalize($0.text)) && $0.text.count <= 60 }
        let mainPaneHeaders = meaningfulHeaders.filter { $0.x > sidebarCutoffX + 0.20 }
        let headerTitle = (mainPaneHeaders.isEmpty ? meaningfulHeaders : mainPaneHeaders)
            .sorted { $0.x < $1.x }
            .first?.text
        let detectedRoomTitle = (headerTitle?.isEmpty == false ? headerTitle! : windowTitle)

        // Parse main chat pane into structured messages
        let (messages, chatDebug) = parseMainChat(
            chatBoxes: chatBoxes,
            platform: platform,
            sidebarCutoffX: sidebarCutoffX,
            knownProfiles: knownProfiles,
            selfAliases: selfAliases
        )
        debugRegions.append(contentsOf: chatDebug)

        let draftText = draftBoxes.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)

        // Match any known people/teams from People & Teams Map appearing in header or speakers
        let speakerSet = Set(messages.compactMap { $0.sender?.lowercased() })
        let normHeader = SecondBrainRAG.normalize(detectedRoomTitle)
        let matchedPeople = knownProfiles.filter { prof in
            let normName = SecondBrainRAG.normalize(prof.displayName)
            guard normName.count >= 2 else { return false }
            if normHeader.contains(normName) { return true }
            if speakerSet.contains(where: { SecondBrainRAG.normalize($0).contains(normName) }) { return true }
            return false
        }

        return ParsedScreenLayout(
            platform: platform,
            detectedRoomTitle: detectedRoomTitle,
            messages: messages,
            draftText: draftText,
            ignoredSidebarCount: ignoredSidebarCount,
            sidebarCutoffX: sidebarCutoffX,
            matchedPeople: matchedPeople,
            debugRegions: debugRegions
        )
    }

    private static func isChromeNoise(_ normalized: String) -> Bool {
        if uiChromeNoise.contains(normalized) { return true }
        let fragments = [
            "pesquisar ", "search ", "configurar agora", "autenticacao", "autenticação",
            "novos itens", "mensagens não lidas", "menções não lidas", "rascunhos e enviados"
        ]
        return fragments.contains(where: { normalized.contains(SecondBrainRAG.normalize($0)) })
    }

    private static func parseMainChat(
        chatBoxes: [OCRBox],
        platform: ChatPlatform,
        sidebarCutoffX: Double,
        knownProfiles: [AudienceProfile],
        selfAliases: [String]
    ) -> ([WindowMessage], [OCRDebugRegion]) {
        let normSelf = Set(selfAliases.map { SecondBrainRAG.normalize($0) })
        let knownNamesNorm = knownProfiles.map { (orig: $0.displayName, norm: SecondBrainRAG.normalize($0.displayName)) }

        if platform == .telegram || platform == .whatsapp {
            return parseBubbleLayout(chatBoxes: chatBoxes, sidebarCutoffX: sidebarCutoffX, knownNamesNorm: knownNamesNorm, normSelf: normSelf)
        }
        return parseSpeakerRowLayout(chatBoxes: chatBoxes, knownNamesNorm: knownNamesNorm, normSelf: normSelf)
    }

    /// Telegram & WhatsApp: right-aligned bubbles are `me`, left-aligned bubbles are `them`.
    private static func parseBubbleLayout(
        chatBoxes: [OCRBox],
        sidebarCutoffX: Double,
        knownNamesNorm: [(orig: String, norm: String)],
        normSelf: Set<String>
    ) -> ([WindowMessage], [OCRDebugRegion]) {
        let paneWidth = max(0.2, 1.0 - sidebarCutoffX)
        var messages: [WindowMessage] = []
        var debug: [OCRDebugRegion] = []
        var currentSender: String? = nil
        var lastSide: String? = nil
        var lastY: Double = 2.0

        for box in chatBoxes {
            let norm = SecondBrainRAG.normalize(box.text)
            if isPureTimestamp(box.text) || uiChromeNoise.contains(norm) {
                debug.append(OCRDebugRegion(box: box, zone: .ignored))
                continue
            }

            let relMidX = (box.midX - sidebarCutoffX) / paneWidth
            let relLeftX = (box.x - sidebarCutoffX) / paneWidth
            let isRightAligned = relMidX >= 0.56 || relLeftX >= 0.42
            let side = isRightAligned ? "me" : "them"

            // In group Telegram/WhatsApp, a short name line right above a left bubble names the sender
            if side == "them", let matchedName = matchStandaloneSpeaker(box.text, knownNamesNorm: knownNamesNorm) {
                currentSender = matchedName
                debug.append(OCRDebugRegion(box: box, zone: .them, speaker: matchedName))
                lastY = box.midY
                continue
            }

            let zone: OCRZoneKind = (side == "me") ? .me : .them
            let senderForMsg = (side == "me") ? nil : currentSender
            debug.append(OCRDebugRegion(box: box, zone: zone, speaker: senderForMsg))

            if let prev = messages.last, lastSide == side, abs(lastY - box.midY) <= 0.055 {
                var merged = prev
                merged.text += " " + box.text
                messages[messages.count - 1] = merged
            } else {
                messages.append(WindowMessage(who: side, sender: senderForMsg, text: box.text))
            }
            lastSide = side
            lastY = box.midY
        }

        return (Array(messages.suffix(12)), debug)
    }

    /// Slack & Discord: left-aligned vertical feed with `Speaker Name  10:42 AM` headers above message lines.
    private static func parseSpeakerRowLayout(
        chatBoxes: [OCRBox],
        knownNamesNorm: [(orig: String, norm: String)],
        normSelf: Set<String>
    ) -> ([WindowMessage], [OCRDebugRegion]) {
        var messages: [WindowMessage] = []
        var debug: [OCRDebugRegion] = []
        var currentSpeaker: String? = nil
        var currentWho: String = "them"
        var lastY: Double = 2.0

        for box in chatBoxes {
            let norm = SecondBrainRAG.normalize(box.text)
            if isPureTimestamp(box.text) || uiChromeNoise.contains(norm) {
                debug.append(OCRDebugRegion(box: box, zone: .ignored))
                continue
            }

            if let speaker = extractSlackSpeakerHeader(box.text, knownNamesNorm: knownNamesNorm) {
                currentSpeaker = speaker
                let nSpeaker = SecondBrainRAG.normalize(speaker)
                currentWho = normSelf.contains(where: { nSpeaker == $0 || nSpeaker.hasPrefix($0 + " ") }) ? "me" : "them"
                debug.append(OCRDebugRegion(box: box, zone: currentWho == "me" ? .me : .them, speaker: speaker))
                lastY = box.midY
                continue
            }

            let zone: OCRZoneKind = (currentWho == "me") ? .me : .them
            debug.append(OCRDebugRegion(box: box, zone: zone, speaker: currentSpeaker))

            if let prev = messages.last,
               prev.who == currentWho,
               prev.sender == currentSpeaker,
               abs(lastY - box.midY) <= 0.055 {
                var merged = prev
                merged.text += " " + box.text
                messages[messages.count - 1] = merged
            } else {
                messages.append(WindowMessage(who: currentWho, sender: currentSpeaker, text: box.text))
            }
            lastY = box.midY
        }

        return (Array(messages.suffix(12)), debug)
    }

    private static func isPureTimestamp(_ text: String) -> Bool {
        text.range(of: #"^\d{1,2}:\d{2}(\s?[APap][Mm])?$"#, options: .regularExpression) != nil
    }

    private static func matchStandaloneSpeaker(_ text: String, knownNamesNorm: [(orig: String, norm: String)]) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 32, !trimmed.contains("."), !trimmed.contains("?"), !trimmed.contains("!") else { return nil }
        let n = SecondBrainRAG.normalize(trimmed)
        if let hit = knownNamesNorm.first(where: { n == $0.norm || n.hasPrefix($0.norm + " ") }) {
            return hit.orig
        }
        return nil
    }

    /// Recognizes Slack/Discord speaker headers such as "Sarah Chen 10:42 AM", "Alex 22:15", or a standalone known person name.
    private static func extractSlackSpeakerHeader(_ text: String, knownNamesNorm: [(orig: String, norm: String)]) -> String? {
        // Pattern: "Name Surname 10:42 AM" or "Name 22:15"
        if let regex = try? NSRegularExpression(pattern: #"^([A-Za-zÀ-ÿ][A-Za-zÀ-ÿ0-9 ._\-]{1,28})\s+\d{1,2}:\d{2}(?:\s?[APap][Mm])?$"#),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let nameRange = Range(match.range(at: 1), in: text) {
            return String(text[nameRange]).trimmingCharacters(in: .whitespaces)
        }
        return matchStandaloneSpeaker(text, knownNamesNorm: knownNamesNorm)
    }
}
