import Foundation

public struct Tier0Output: Sendable {
    public var findings: [ReasonFinding]
    public var severity: SeverityClass
    public var roomHeat: ConversationHeat
    public var myUnansweredCount: Int
    public var burstShouldHold: Bool
    public var decisionPressureDetected: Bool
    public var calloutActive: Bool
}

/// Fast (< 1ms) deterministic rules: Burst Buffer, Hard Blocklist (C3), Register, Timing, Risky Attachment, and Decision Pressure.
public final class Tier0Engine: @unchecked Sendable {
    private struct SentRecord {
        let timestamp: Date
    }

    private var sentHistory: [String: [SentRecord]] = [:]
    private var burstReleasedUntil: [String: Date] = [:]

    public init() {}

    public func recordSent(entityKey: String, at date: Date = Date()) {
        let key = entityKey.lowercased()
        var list = sentHistory[key, default: []]
        list.append(SentRecord(timestamp: date))
        // Keep last 120 seconds only
        let cutoff = date.addingTimeInterval(-120)
        list = list.filter { $0.timestamp >= cutoff }
        sentHistory[key] = list
    }

    public func recordIncomingReply(entityKey: String, kind: ChatKind) {
        if kind == .dm {
            sentHistory[entityKey.lowercased()] = []
        }
    }

    public func releaseBurst(entityKey: String, minutes: Int = 10, now: Date = Date()) {
        burstReleasedUntil[entityKey.lowercased()] = now.addingTimeInterval(TimeInterval(minutes * 60))
    }

    public func evaluate(
        request: EvaluateRequest,
        audience: AudienceProfile,
        config: AppConfig,
        now: Date = Date()
    ) -> Tier0Output {
        let draft = request.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        var findings: [ReasonFinding] = []
        var severity: SeverityClass = .c0

        let key = request.conversation.entityKey.lowercased()
        let windowSec: TimeInterval = request.conversation.kind == .dm ? 45.0 : 60.0
        let cutoff = now.addingTimeInterval(-windowSec)
        let recentSent = (sentHistory[key] ?? []).filter { $0.timestamp >= cutoff }
        let myUnanswered = recentSent.count

        // Detect recent callout or heated room from window
        let calloutActive = detectCallout(in: request.window)
        let roomHeat = estimateHeat(window: request.window, draft: draft, calloutActive: calloutActive)

        // 1. Hard blocklist (C3) — always highest priority, except 1:1 close_friend/family is chip-only per spec
        if let matchedTerm = matchHardBlocklist(draft: draft, blocklist: config.hardBlocklist) {
            let isPersonal1on1 = request.conversation.kind == .dm && (audience.domain == .closeFriend || audience.domain == .family)
            findings.append(ReasonFinding(code: .slurGroup, snippet: matchedTerm, detail: isPersonal1on1 ? "1:1 personal exception" : "hard blocklist"))
            severity = max(severity, isPersonal1on1 ? .c1 : .c3)
        }

        // 2. Burst Buffer ("Buffer de Rajada") — arms on 3rd consecutive message
        var burstShouldHold = false
        let isBurstExemptDomain = audience.domain == .closeFriend || audience.domain == .family || audience.isIncidentChannel
        let isBurstReleased = (burstReleasedUntil[key] ?? .distantPast) > now
        if config.burstEnabled && !isBurstExemptDomain && !isBurstReleased && !isShortCorrection(draft) {
            if myUnanswered >= 2 {
                burstShouldHold = true
                findings.append(ReasonFinding(code: .burstN, detail: "\(myUnanswered + 1) in a row"))
                severity = max(severity, .c1)
            }
        }

        // 3. Risky attachment after a callout / complaint
        if request.hasAttachment && (calloutActive || roomHeat == .heated) {
            findings.append(ReasonFinding(code: .riskyAttachment, detail: "attachment in warm/callout thread"))
            severity = max(severity, .c2)
        }

        // 4. CAPS_EXCESS (ignoring code blocks and short acronyms)
        if hasExcessCaps(draft) {
            findings.append(ReasonFinding(code: .capsExcess))
            severity = max(severity, .c1)
        }

        // 5. EXCLAIM_EXCESS
        let exclaimCount = draft.filter { $0 == "!" }.count
        if exclaimCount > audience.toneEnvelope.maxExclamations && exclaimCount >= 2 {
            findings.append(ReasonFinding(code: .exclaimExcess, detail: "\(exclaimCount) exclamations"))
            severity = max(severity, .c1)
        }

        // 6. BAD_TIMING (work sphere outside quiet hours or on weekend)
        if audience.domain.sphere == .work && isQuietHours(date: now, startHour: config.quietHoursStart, endHour: config.quietHoursEnd) {
            findings.append(ReasonFinding(code: .badTiming, detail: formatLocalTime(now)))
            severity = max(severity, .c1)
        }

        // 7. LENGTH_OVER (wall of text in high-stakes chat)
        if draft.count > 650 && audience.riskTier == .high {
            findings.append(ReasonFinding(code: .lengthOver, detail: "\(draft.count) chars"))
            severity = max(severity, .c1)
        }

        // 8. Decision Pressure / Premature Commitment ("Wait is also an option")
        var decisionPressure = false
        if config.decisionHelperEnabled {
            let incomingPressure = detectDecisionPressure(in: request.window)
            let draftCommitment = detectPrematureCommitment(in: draft)
            if incomingPressure {
                decisionPressure = true
                findings.append(ReasonFinding(code: .decisionPressure, detail: "incoming pressure to decide"))
                severity = max(severity, .c1)
            }
            if draftCommitment && (incomingPressure || audience.riskTier == .high) {
                decisionPressure = true
                findings.append(ReasonFinding(code: .prematureCommitment, detail: "fast commitment in draft"))
                severity = max(severity, .c1)
            }
        }

        return Tier0Output(
            findings: findings,
            severity: severity,
            roomHeat: roomHeat,
            myUnansweredCount: myUnanswered,
            burstShouldHold: burstShouldHold,
            decisionPressureDetected: decisionPressure,
            calloutActive: calloutActive
        )
    }

    // MARK: - Detectors

    private func isShortCorrection(_ draft: String) -> Bool {
        if draft.hasPrefix("*") { return true }
        let words = draft.split(whereSeparator: { $0.isWhitespace })
        return words.count <= 2 && draft.count <= 18
    }

    private func matchHardBlocklist(draft: String, blocklist: [String]) -> String? {
        guard !blocklist.isEmpty else { return nil }
        let normDraft = SecondBrainRAG.normalize(draft)
        for rawTerm in blocklist {
            let term = SecondBrainRAG.normalize(rawTerm.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !term.isEmpty else { continue }
            let escaped = NSRegularExpression.escapedPattern(for: term)
            if let regex = try? NSRegularExpression(pattern: #"\b"# + escaped + #"\b"#),
               regex.firstMatch(in: normDraft, range: NSRange(normDraft.startIndex..., in: normDraft)) != nil {
                return rawTerm
            }
        }
        return nil
    }

    private func hasExcessCaps(_ draft: String) -> Bool {
        // Ignore code blocks
        let withoutCode = draft.replacingOccurrences(of: #"```[\s\S]*?```|`[^`]+`"#, with: "", options: .regularExpression)
        let words = withoutCode.split(whereSeparator: { $0.isWhitespace })
        let allCapsLongWords = words.filter { word in
            let letters = word.filter { $0.isLetter }
            return letters.count >= 4 && letters.allSatisfy { $0.isUppercase }
        }
        if allCapsLongWords.count >= 2 { return true }
        let letters = withoutCode.filter { $0.isLetter }
        if letters.count >= 14 {
            let upper = letters.filter { $0.isUppercase }.count
            return Double(upper) / Double(letters.count) >= 0.65
        }
        return false
    }

    private func isQuietHours(date: Date, startHour: Int, endHour: Int) -> Bool {
        let cal = Calendar.current
        let comps = cal.dateComponents([.hour, .weekday], from: date)
        let weekday = comps.weekday ?? 2 // 1=Sun, 7=Sat
        if weekday == 1 || weekday == 7 { return true }
        let hour = comps.hour ?? 12
        if startHour > endHour {
            return hour >= startHour || hour < endHour
        }
        return hour >= startHour && hour < endHour
    }

    private func formatLocalTime(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "EEE HH:mm"
        return fmt.string(from: date)
    }

    private func detectCallout(in window: [WindowMessage]) -> Bool {
        let patterns = [
            // PT-BR
            "não gostei", "nao gostei", "inaceitável", "inaceitavel", "absurdo", "falta de respeito",
            "passou dos limites", "muito ríspido", "muito rispido", "reclamação", "reclamacao",
            // EN
            "unacceptable", "disrespectful", "out of line", "crossed a line", "calm down", "not okay",
            "harsh", "complaint", "please stop",
            // ES
            "no me gustó", "no me gusto", "inaceptable", "falta de respeto", "te pasaste",
            "fuera de lugar", "cálmate", "calmate", "por favor para", "muy brusco", "queja"
        ]
        for msg in window.suffix(6) where msg.who != "me" {
            let norm = SecondBrainRAG.normalize(msg.text)
            if patterns.contains(where: { norm.contains(SecondBrainRAG.normalize($0)) }) {
                return true
            }
        }
        return false
    }

    private func estimateHeat(window: [WindowMessage], draft: String, calloutActive: Bool) -> ConversationHeat {
        if calloutActive { return .heated }
        let heatedDraftSignals = [
            "ridículo", "ridiculo", "absurdo", "palhaçada", "palhacada", "idiota", "burro",
            "bullshit", "ridiculous", "stupid", "wtf", "ffs",
            "tontería", "tonteria", "estúpido", "estupido", "basura", "payasada", "imbécil", "imbecil"
        ]
        let normDraft = SecondBrainRAG.normalize(draft)
        if heatedDraftSignals.contains(where: { normDraft.contains(SecondBrainRAG.normalize($0)) }) {
            return .heated
        }
        let exclaims = draft.filter { $0 == "!" || $0 == "?" }.count
        if exclaims >= 3 || hasExcessCaps(draft) {
            return .warm
        }
        return .calm
    }

    private func detectDecisionPressure(in window: [WindowMessage]) -> Bool {
        let pressurePhrases = [
            // PT-BR
            "preciso saber agora", "preciso de uma resposta hoje", "me confirma agora", "pode confirmar agora",
            "fechamos agora", "consegue fechar hoje", "até hoje", "ate hoje", "urgente", "decisão agora", "decisao agora",
            "me diz sim ou não", "sim ou nao", "consegue entregar", "promete", "topa fechar",
            // EN
            "need an answer now", "need to know today", "can you confirm right now", "yes or no",
            "can you commit", "sign off today", "asap", "before eod", "right away", "on the spot",
            "approve now", "need your decision", "by end of day",
            // ES
            "necesito saber ahora", "necesito respuesta hoy", "confírmame ahora", "confirmame ahora",
            "cerramos hoy", "puedes confirmar ya", "sí o no", "si o no", "antes de hoy",
            "lo antes posible", "puedes comprometerte", "necesito tu decisión", "necesito tu decision", "para hoy mismo"
        ]
        for msg in window.suffix(4) where msg.who != "me" {
            let norm = SecondBrainRAG.normalize(msg.text)
            if pressurePhrases.contains(where: { norm.contains(SecondBrainRAG.normalize($0)) }) {
                return true
            }
        }
        return false
    }

    private func detectPrematureCommitment(in draft: String) -> Bool {
        let commitPhrases = [
            // PT-BR
            "pode deixar que eu faço", "pode deixar que faco", "fechado, entrego", "eu garanto",
            "sim, faço hoje", "sim faco hoje", "aceito o valor", "pode contar comigo amanhã", "fechado então",
            // EN
            "deal, i'll do it", "i promise", "i guarantee", "yes i'll ship it today", "count me in for sure",
            "i accept", "we'll have it done tonight", "sure, i can commit",
            // ES
            "trato hecho", "te lo garantizo", "te prometo", "sí, lo entrego hoy", "si, lo entrego hoy",
            "cuenta conmigo mañana", "acepto el precio", "lo tengo listo esta noche", "me comprometo hoy"
        ]
        let norm = SecondBrainRAG.normalize(draft)
        return commitPhrases.contains(where: { norm.contains(SecondBrainRAG.normalize($0)) })
    }
}
