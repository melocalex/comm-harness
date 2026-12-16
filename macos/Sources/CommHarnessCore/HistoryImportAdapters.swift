import CryptoKit
import Foundation

/// Local, user-selected file export parsers for M1:
/// 1. Slack export JSON
/// 2. WhatsApp per-chat TXT (Android/iOS, PT-BR/EN, multiline, system lines)
/// 3. Telegram Desktop JSON (single & multi-chat, mixed text entities, forwarded excluded from self voice)
/// 4. Gmail Takeout MBOX (MIME decoding, confirmed aliases, strips signatures/quotes/automated mail)
public enum HistoryImportAdapters {
    public static let maxImportBytes = 50 * 1024 * 1024 // 50 MB safety bound

    public enum ImportError: Error, LocalizedError {
        case fileTooLarge(Int)
        case unsafeArchivePath(String)
        case invalidFormat(String)
        case botIdentityDisallowed(String)

        public var errorDescription: String? {
            switch self {
            case .fileTooLarge(let sz): return "Export file exceeds local size limit (\(sz) bytes)."
            case .unsafeArchivePath(let p): return "Rejected unsafe archive path: \(p)"
            case .invalidFormat(let msg): return "Invalid export format: \(msg)"
            case .botIdentityDisallowed(let id): return "Bot identity (\(id)) cannot be used as Alex's human user ID."
            }
        }
    }

    public static func validateArchiveEntryPath(_ entryPath: String) throws {
        let normalized = entryPath.replacingOccurrences(of: "\\", with: "/")
        if normalized.hasPrefix("/") || normalized.contains("../") || normalized == ".." {
            throw ImportError.unsafeArchivePath(entryPath)
        }
    }

    public static func detectLanguage(_ text: String) -> String {
        let lower = text.folding(options: .diacriticInsensitive, locale: .current).lowercased()
        let ptHits = ["voce", "nao", "pra", "valeu", "fechado", "amanha", "calma", "hoje", "obrigado", "beleza", "to ", "ta ", "blz"].filter { lower.contains($0) }.count
        let esHits = ["necesito", "puedes", "manana", "cerramos", "hoy", "revisar", "confirmar", "gracias", "dale"].filter { lower.contains($0) }.count
        let enHits = ["the ", "please", "thanks", "check", "deploy", "staging", "review", "update", "looks good", "got it"].filter { lower.contains($0) }.count
        if ptHits > 0 && enHits > 0 { return "mixed" }
        if ptHits >= esHits && ptHits > 0 { return "pt" }
        if esHits > ptHits && esHits > 0 { return "es" }
        return "en"
    }

    static func looksSensitiveOrAbusive(_ text: String) -> Bool {
        let lower = text.lowercased()
        if lower.contains("sk-") || lower.contains("aiza") || lower.contains("ghp_") || lower.contains("bearer ") {
            return true
        }
        let abuseTokens = ["fucking prick", "fuck ass", "bictch", "vai se foder", "filho da puta", "seu idiota", "eres un idiota"]
        return abuseTokens.contains { lower.contains($0) }
    }

    static func stableFingerprint(components: [String]) -> String {
        let joined = components.joined(separator: "|")
        let digest = SHA256.hash(data: Data(joined.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 1. Slack Export JSON Adapter

    public static func parseSlackExportJSON(
        data: Data,
        channelId: String,
        channelName: String,
        visibility: ConversationVisibility,
        userMap: [String: String],
        identity: ConfirmedSelfIdentity,
        provenance: String = "slack-export.json"
    ) throws -> HistoryImportPreview {
        if data.count > maxImportBytes { throw ImportError.fileTooLarge(data.count) }
        for uid in identity.selfUserIds where uid.uppercased().hasPrefix("B") {
            throw ImportError.botIdentityDisallowed(uid)
        }

        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw ImportError.invalidFormat("Expected JSON array of Slack message objects.")
        }

        var messages: [NormalizedHistoryMessage] = []
        var ignored = 0
        var warnings: [String] = []
        var ambiguous: Set<String> = []
        var outgoing = 0
        var incoming = 0
        var sawThreadRef = false

        for row in rows {
            guard (row["type"] as? String) == "message" else {
                ignored += 1
                continue
            }
            let subtype = (row["subtype"] as? String) ?? ""
            let isDeleted = subtype == "message_deleted" || subtype == "tombstone"
            if subtype == "channel_join" || subtype == "channel_leave" || subtype == "bot_message" {
                ignored += 1
                continue
            }

            let tsStr = (row["ts"] as? String) ?? (row["deleted_ts"] as? String) ?? ""
            guard let tsDouble = Double(tsStr) else {
                ignored += 1
                continue
            }
            let tsDate = Date(timeIntervalSince1970: tsDouble)
            let threadTs = row["thread_ts"] as? String
            if let replyCount = row["reply_count"] as? Int, replyCount > 0 {
                sawThreadRef = true
            }

            let nestedMsg = (row["message"] as? [String: Any])
            let rawUser = (nestedMsg?["user"] as? String) ?? (row["user"] as? String) ?? ""
            let rawText = ((nestedMsg?["text"] as? String) ?? (row["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let isEdited = (row["edited"] != nil) || (subtype == "message_changed")

            if rawUser.isEmpty && !isDeleted {
                ambiguous.insert("unknown-slack-user")
                ignored += 1
                continue
            }

            let isSelf = identity.selfUserIds.contains(rawUser)
            let direction: MessageDirection = isDeleted ? .system : (isSelf ? .outgoing : .incoming)
            if direction == .outgoing { outgoing += 1 }
            if direction == .incoming { incoming += 1 }

            let displayName = userMap[rawUser] ?? rawUser
            let scopedId = "slack:\(identity.accountId):\(channelId):\(tsStr)"
            let eligible = direction == .outgoing && !isDeleted && !rawText.isEmpty && !looksSensitiveOrAbusive(rawText)

            messages.append(NormalizedHistoryMessage(
                id: scopedId,
                source: .slackExport,
                accountId: identity.accountId,
                scope: identity.scope,
                conversationId: channelId,
                conversationTitle: channelName,
                visibility: visibility,
                threadId: threadTs,
                providerMessageId: tsStr,
                timestamp: tsDate,
                authorId: rawUser,
                authorDisplayName: displayName,
                direction: direction,
                language: detectLanguage(rawText),
                text: rawText,
                replyToMessageId: threadTs == tsStr ? nil : threadTs,
                isForwarded: false,
                isEdited: isEdited,
                isDeleted: isDeleted,
                isEligibleStyleSample: eligible,
                provenance: provenance
            ))
        }

        if sawThreadRef {
            warnings.append("Some threads referenced reply_count; confirm thread reply files were included.")
        }

        return HistoryImportPreview(
            source: .slackExport,
            accountId: identity.accountId,
            totalRowsRead: rows.count,
            parsedMessages: messages.count,
            outgoingCount: outgoing,
            incomingCount: incoming,
            ignoredRows: ignored,
            duplicateRows: 0,
            ambiguousAuthors: Array(ambiguous).sorted(),
            ambiguousDateFormats: false,
            warnings: warnings,
            earliestDate: messages.map(\.timestamp).min(),
            latestDate: messages.map(\.timestamp).max(),
            messages: messages
        )
    }

    // MARK: - 2. WhatsApp Per-Chat TXT Adapter

    public static func parseWhatsAppExportTXT(
        text: String,
        conversationId: String,
        conversationTitle: String,
        visibility: ConversationVisibility,
        identity: ConfirmedSelfIdentity,
        dayFirst: Bool? = nil,
        provenance: String = "whatsapp-chat.txt"
    ) throws -> HistoryImportPreview {
        let dataLen = text.utf8.count
        if dataLen > maxImportBytes { throw ImportError.fileTooLarge(dataLen) }

        // Matches Android (`12/03/2026, 14:22 - Name: msg`) and iOS (`[12/03/2026, 14:22:05] Name: msg`)
        let lineRegex = try NSRegularExpression(
            pattern: #"^\[?(\d{1,2})/(\d{1,2})/(\d{2,4}),?\s+(\d{1,2}:\d{2}(?::\d{2})?(?:\s?[APap][Mm])?)\]?(?:\s*-\s*|\s+)(.*)$"#
        )

        struct RawEntry {
            let d1: Int
            let d2: Int
            let year: Int
            let timeStr: String
            let payload: String
            var lines: [String]
        }

        let rawLines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var entries: [RawEntry] = []
        var ignored = 0

        for line in rawLines {
            let cleanLine = line.replacingOccurrences(of: "\u{200E}", with: "").replacingOccurrences(of: "\u{200F}", with: "")
            let nsRange = NSRange(cleanLine.startIndex..., in: cleanLine)
            if let m = lineRegex.firstMatch(in: cleanLine, range: nsRange),
               let r1 = Range(m.range(at: 1), in: cleanLine),
               let r2 = Range(m.range(at: 2), in: cleanLine),
               let r3 = Range(m.range(at: 3), in: cleanLine),
               let r4 = Range(m.range(at: 4), in: cleanLine),
               let r5 = Range(m.range(at: 5), in: cleanLine) {
                let n1 = Int(cleanLine[r1]) ?? 1
                let n2 = Int(cleanLine[r2]) ?? 1
                var yr = Int(cleanLine[r3]) ?? 2026
                if yr < 100 { yr += 2000 }
                let timeStr = String(cleanLine[r4])
                let payload = String(cleanLine[r5])
                entries.append(RawEntry(d1: n1, d2: n2, year: yr, timeStr: timeStr, payload: payload, lines: [payload]))
            } else if !entries.isEmpty {
                // Multiline continuation
                entries[entries.count - 1].lines.append(cleanLine)
            } else if !cleanLine.trimmingCharacters(in: .whitespaces).isEmpty {
                ignored += 1
            }
        }

        // Detect date format ambiguity (if all d1 <= 12 and d2 <= 12 and caller didn't specify)
        let hasDayOver12 = entries.contains { $0.d1 > 12 }
        let hasMonthOver12 = entries.contains { $0.d2 > 12 }
        let resolvedDayFirst = dayFirst ?? (hasDayOver12 || !hasMonthOver12)
        let ambiguousDates = (dayFirst == nil) && !hasDayOver12 && !hasMonthOver12 && !entries.isEmpty

        let selfLower = Set(identity.selfLabels.map { $0.lowercased() })
        var messages: [NormalizedHistoryMessage] = []
        var outgoing = 0
        var incoming = 0
        var warnings: [String] = []
        var ambiguousAuthors: Set<String> = []
        var occurrenceCounter: [String: Int] = [:]

        let cal = Calendar(identifier: .gregorian)
        for (idx, entry) in entries.enumerated() {
            let fullBody = entry.lines.joined(separator: "\n")
            guard let colonIdx = fullBody.firstIndex(of: ":") else {
                // System message (encryption notice, added to group, etc.)
                ignored += 1
                continue
            }
            let sender = String(fullBody[..<colonIdx]).trimmingCharacters(in: .whitespaces)
            let body = String(fullBody[fullBody.index(after: colonIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)

            if sender.isEmpty || body.isEmpty || body == "<Media omitted>" || body == "<Mídia oculta>" || body.contains("omitted") {
                ignored += 1
                continue
            }

            let day = resolvedDayFirst ? entry.d1 : entry.d2
            let month = resolvedDayFirst ? entry.d2 : entry.d1
            let timeParts = entry.timeStr.components(separatedBy: ":")
            let hour = Int(timeParts[0].filter(\.isNumber)) ?? 12
            let minute = timeParts.count > 1 ? (Int(timeParts[1].filter(\.isNumber)) ?? 0) : 0
            let second = timeParts.count > 2 ? (Int(timeParts[2].filter(\.isNumber)) ?? 0) : 0
            var comps = DateComponents()
            comps.year = entry.year
            comps.month = max(1, min(12, month))
            comps.day = max(1, min(31, day))
            comps.hour = max(0, min(23, hour))
            comps.minute = max(0, min(59, minute))
            comps.second = max(0, min(59, second))
            let tsDate = cal.date(from: comps) ?? Date(timeIntervalSince1970: Double(idx))

            let senderLower = sender.lowercased()
            let isSelf = selfLower.contains(senderLower)
            if selfLower.isEmpty {
                ambiguousAuthors.insert(sender)
            }
            let direction: MessageDirection = isSelf ? .outgoing : .incoming
            if direction == .outgoing { outgoing += 1 } else { incoming += 1 }

            // Conservative local fingerprint preserves two legitimate identical "ok" replies at distinct timestamps
            let baseSlot = "\(identity.accountId)|\(conversationId)|\(Int(tsDate.timeIntervalSince1970))|\(senderLower)|\(body)"
            let occ = (occurrenceCounter[baseSlot] ?? 0) + 1
            occurrenceCounter[baseSlot] = occ
            let fp = stableFingerprint(components: [baseSlot, String(occ)])
            let eligible = direction == .outgoing && !looksSensitiveOrAbusive(body)

            messages.append(NormalizedHistoryMessage(
                id: "wa:\(identity.accountId):\(conversationId):\(fp)",
                source: .whatsappTxt,
                accountId: identity.accountId,
                scope: identity.scope,
                conversationId: conversationId,
                conversationTitle: conversationTitle,
                visibility: visibility,
                providerMessageId: nil,
                timestamp: tsDate,
                authorId: "wa:\(conversationId):\(senderLower)",
                authorDisplayName: sender,
                direction: direction,
                language: detectLanguage(body),
                text: body,
                isEligibleStyleSample: eligible,
                provenance: provenance
            ))
        }

        if ambiguousDates {
            warnings.append("Day/month order could not be proven from dates alone; confirm DD/MM vs MM/DD.")
        }
        if !ambiguousAuthors.isEmpty {
            warnings.append("Self identity label was not configured; confirm which display name is yours.")
        }

        return HistoryImportPreview(
            source: .whatsappTxt,
            accountId: identity.accountId,
            totalRowsRead: entries.count,
            parsedMessages: messages.count,
            outgoingCount: outgoing,
            incomingCount: incoming,
            ignoredRows: ignored,
            duplicateRows: 0,
            ambiguousAuthors: Array(ambiguousAuthors).sorted(),
            ambiguousDateFormats: ambiguousDates,
            warnings: warnings,
            earliestDate: messages.map(\.timestamp).min(),
            latestDate: messages.map(\.timestamp).max(),
            messages: messages
        )
    }

    // MARK: - 3. Telegram Desktop JSON Adapter (Single & Multi-Chat)

    public static func parseTelegramExportJSON(
        data: Data,
        identity: ConfirmedSelfIdentity,
        defaultVisibility: ConversationVisibility = .privateDM,
        provenance: String = "telegram-result.json"
    ) throws -> HistoryImportPreview {
        if data.count > maxImportBytes { throw ImportError.fileTooLarge(data.count) }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ImportError.invalidFormat("Expected Telegram Desktop JSON root object.")
        }

        // Supports both single-chat export (`messages: [...]`) and multi-chat export (`chats: { list: [...] }`)
        let chatList: [[String: Any]]
        if let chatsObj = root["chats"] as? [String: Any], let list = chatsObj["list"] as? [[String: Any]] {
            chatList = list
        } else if root["messages"] is [[String: Any]] {
            chatList = [root]
        } else {
            throw ImportError.invalidFormat("No chats or messages array found in Telegram JSON.")
        }

        var messages: [NormalizedHistoryMessage] = []
        var totalRead = 0
        var ignored = 0
        var outgoing = 0
        var incoming = 0
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoSimple = ISO8601DateFormatter()

        for chat in chatList {
            let chatId = String(describing: chat["id"] ?? "unknown")
            let chatName = (chat["name"] as? String) ?? "Telegram Chat \(chatId)"
            let chatType = (chat["type"] as? String) ?? "personal_chat"
            let vis: ConversationVisibility = chatType == "personal_chat" ? .privateDM : (chatType.contains("group") ? defaultVisibility : .externalGroup)
            let rows = (chat["messages"] as? [[String: Any]]) ?? []
            totalRead += rows.count

            for row in rows {
                guard (row["type"] as? String) == "message" else {
                    ignored += 1
                    continue
                }
                let text = flattenTelegramText(row["text"])
                if text.isEmpty {
                    ignored += 1
                    continue
                }
                let msgId = String(describing: row["id"] ?? UUID().uuidString)
                let fromId = (row["from_id"] as? String) ?? ""
                let fromName = (row["from"] as? String) ?? fromId
                let isForwarded = row["forwarded_from"] != nil
                let replyTo = row["reply_to_message_id"].map { String(describing: $0) }
                let dateUnix = (row["date_unixtime"] as? String).flatMap(Double.init)
                let dateStr = (row["date"] as? String) ?? ""
                let tsDate = dateUnix.map { Date(timeIntervalSince1970: $0) }
                    ?? iso.date(from: dateStr)
                    ?? isoSimple.date(from: dateStr + "Z")
                    ?? Date()

                let isSelf = identity.selfUserIds.contains(fromId)
                let direction: MessageDirection = isSelf ? .outgoing : .incoming
                if direction == .outgoing { outgoing += 1 } else { incoming += 1 }

                // NEVER learn a forwarded author's voice as Alex's own style!
                let eligible = direction == .outgoing && !isForwarded && !looksSensitiveOrAbusive(text)

                messages.append(NormalizedHistoryMessage(
                    id: "tg:\(identity.accountId):\(chatId):\(msgId)",
                    source: .telegramJson,
                    accountId: identity.accountId,
                    scope: identity.scope,
                    conversationId: chatId,
                    conversationTitle: chatName,
                    visibility: vis,
                    providerMessageId: msgId,
                    timestamp: tsDate,
                    authorId: fromId,
                    authorDisplayName: fromName,
                    direction: direction,
                    language: detectLanguage(text),
                    text: text,
                    replyToMessageId: replyTo,
                    isForwarded: isForwarded,
                    isEligibleStyleSample: eligible,
                    provenance: provenance
                ))
            }
        }

        return HistoryImportPreview(
            source: .telegramJson,
            accountId: identity.accountId,
            totalRowsRead: totalRead,
            parsedMessages: messages.count,
            outgoingCount: outgoing,
            incomingCount: incoming,
            ignoredRows: ignored,
            duplicateRows: 0,
            ambiguousAuthors: [],
            ambiguousDateFormats: false,
            warnings: [],
            earliestDate: messages.map(\.timestamp).min(),
            latestDate: messages.map(\.timestamp).max(),
            messages: messages
        )
    }

    private static func flattenTelegramText(_ raw: Any?) -> String {
        if let s = raw as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let arr = raw as? [Any] {
            return arr.compactMap { elem -> String? in
                if let s = elem as? String { return s }
                if let dict = elem as? [String: Any], let t = dict["text"] as? String { return t }
                return nil
            }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    // MARK: - 4. Gmail Takeout MBOX Adapter

    public static func parseGmailMbox(
        text: String,
        identity: ConfirmedSelfIdentity,
        provenance: String = "takeout.mbox"
    ) throws -> HistoryImportPreview {
        if text.utf8.count > maxImportBytes { throw ImportError.fileTooLarge(text.utf8.count) }

        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let rawBlocks = normalized.components(separatedBy: "\nFrom ")
        var messages: [NormalizedHistoryMessage] = []
        var ignored = 0
        var outgoing = 0
        var incoming = 0
        let selfEmailSet = Set(identity.selfEmails.map { $0.lowercased() })

        for (idx, rawBlock) in rawBlocks.enumerated() {
            let block = idx == 0 ? rawBlock : "From " + rawBlock
            guard !block.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            guard let splitRange = block.range(of: "\n\n") else {
                ignored += 1
                continue
            }
            let headerSection = String(block[..<splitRange.lowerBound])
            let rawBody = String(block[splitRange.upperBound...])
            let headers = parseEmailHeaders(headerSection)

            // Skip automated mail & newsletters
            if headers["list-unsubscribe"] != nil ||
               (headers["auto-submitted"]?.lowercased() ?? "no") != "no" ||
               (headers["from"]?.lowercased().contains("noreply") == true) ||
               (headers["from"]?.lowercased().contains("no-reply") == true) {
                ignored += 1
                continue
            }

            let fromHeader = headers["from"] ?? ""
            let fromEmail = extractEmailAddress(fromHeader)
            let toHeader = headers["to"] ?? ""
            let ccHeader = headers["cc"] ?? ""
            let allRecipients = extractAllEmails(toHeader + "," + ccHeader)
            let subject = decodeMIMEHeader(headers["subject"] ?? "(no subject)")
            let messageId = (headers["message-id"] ?? stableFingerprint(components: [fromEmail, subject, String(idx)])).trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
            let inReplyTo = headers["in-reply-to"]?.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
            let refs = headers["references"]?.components(separatedBy: .whitespaces).first?.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
            let threadId = refs ?? inReplyTo ?? messageId

            let transferEncoding = (headers["content-transfer-encoding"] ?? "").lowercased()
            let decodedBody = decodeEmailBody(rawBody, encoding: transferEncoding)
            let cleanedBody = stripEmailQuotesAndSignature(decodedBody)

            if cleanedBody.isEmpty {
                ignored += 1
                continue
            }

            let isSelf = !fromEmail.isEmpty && selfEmailSet.contains(fromEmail)
            let direction: MessageDirection = isSelf ? .outgoing : .incoming
            if direction == .outgoing { outgoing += 1 } else { incoming += 1 }

            let isExternal = allRecipients.contains { email in
                guard let dom = email.split(separator: "@").last.map(String.init)?.lowercased() else { return true }
                return !identity.internalDomains.isEmpty && !identity.internalDomains.contains(dom)
            }
            let vis: ConversationVisibility = (allRecipients.count > 1 || isExternal) ? .emailGroup : .emailDirect
            let isForwarded = subject.lowercased().hasPrefix("fwd:") || decodedBody.contains("---------- Forwarded message")
            let eligible = direction == .outgoing && !isForwarded && !looksSensitiveOrAbusive(cleanedBody)

            let dateVal = parseRFC2822Date(headers["date"]) ?? Date()

            messages.append(NormalizedHistoryMessage(
                id: "gmail:\(identity.accountId):\(messageId)",
                source: .gmailMbox,
                accountId: identity.accountId,
                scope: identity.scope,
                conversationId: threadId,
                conversationTitle: subject,
                visibility: vis,
                threadId: threadId,
                providerMessageId: messageId,
                timestamp: dateVal,
                authorId: fromEmail,
                authorDisplayName: fromHeader,
                direction: direction,
                language: detectLanguage(cleanedBody),
                text: cleanedBody,
                replyToMessageId: inReplyTo,
                isForwarded: isForwarded,
                isEligibleStyleSample: eligible,
                provenance: provenance
            ))
        }

        return HistoryImportPreview(
            source: .gmailMbox,
            accountId: identity.accountId,
            totalRowsRead: rawBlocks.count,
            parsedMessages: messages.count,
            outgoingCount: outgoing,
            incomingCount: incoming,
            ignoredRows: ignored,
            duplicateRows: 0,
            ambiguousAuthors: [],
            ambiguousDateFormats: false,
            warnings: [],
            earliestDate: messages.map(\.timestamp).min(),
            latestDate: messages.map(\.timestamp).max(),
            messages: messages
        )
    }

    private static func parseEmailHeaders(_ section: String) -> [String: String] {
        var map: [String: String] = [:]
        var lastKey: String?
        for line in section.components(separatedBy: "\n") {
            if line.hasPrefix("From ") && lastKey == nil { continue }
            if (line.hasPrefix(" ") || line.hasPrefix("\t")), let k = lastKey {
                map[k] = (map[k] ?? "") + " " + line.trimmingCharacters(in: .whitespaces)
            } else if let idx = line.firstIndex(of: ":") {
                let k = String(line[..<idx]).trimmingCharacters(in: .whitespaces).lowercased()
                let v = String(line[line.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
                map[k] = v
                lastKey = k
            }
        }
        return map
    }

    private static func extractEmailAddress(_ header: String) -> String {
        if let start = header.firstIndex(of: "<"), let end = header.firstIndex(of: ">"), start < end {
            return String(header[header.index(after: start)..<end]).trimmingCharacters(in: .whitespaces).lowercased()
        }
        return header.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func extractAllEmails(_ header: String) -> [String] {
        header.components(separatedBy: ",").map { extractEmailAddress($0) }.filter { $0.contains("@") }
    }

    private static func decodeMIMEHeader(_ s: String) -> String {
        // Minimal UTF-8 Q/B encoded-word decoder
        guard s.contains("=?") else { return s }
        return s.replacingOccurrences(of: "=\\?UTF-8\\?Q\\?([^?]+)\\?=", with: "$1", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "_", with: " ")
    }

    private static func decodeEmailBody(_ raw: String, encoding: String) -> String {
        if encoding.contains("base64") {
            let compact = raw.components(separatedBy: .whitespacesAndNewlines).joined()
            if let data = Data(base64Encoded: compact), let s = String(data: data, encoding: .utf8) {
                return s
            }
        }
        if encoding.contains("quoted-printable") {
            return raw.replacingOccurrences(of: "=\n", with: "")
                .replacingOccurrences(of: "=3D", with: "=")
                .replacingOccurrences(of: "=20", with: " ")
        }
        return raw
    }

    public static func stripEmailQuotesAndSignature(_ body: String) -> String {
        var kept: [String] = []
        for line in body.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "--" || trimmed == "-- " { break }
            if trimmed.hasPrefix("On ") && trimmed.hasSuffix("wrote:") { break }
            if trimmed.hasPrefix("Em ") && trimmed.hasSuffix("escreveu:") { break }
            if trimmed.hasPrefix("---------- Forwarded message") { break }
            if trimmed.hasPrefix(">") { continue }
            kept.append(line)
        }
        return kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseRFC2822Date(_ str: String?) -> Date? {
        guard let str, !str.isEmpty else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for fmt in [
            "EEE, dd MMM yyyy HH:mm:ss Z",
            "dd MMM yyyy HH:mm:ss Z",
            "EEE, d MMM yyyy HH:mm:ss Z",
        ] {
            df.dateFormat = fmt
            if let d = df.date(from: str) { return d }
        }
        return nil
    }
}
