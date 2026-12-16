import Foundation

/// Translates verdicts & reason codes into either:
/// - Normal mode: crisp, human, factual 1-line feedback (zero lecturing)
/// - Office / Stealth mode: ultra-subtle monochrome dot + neutral editing-helper copy
public enum StealthCopy {
    public static func buildPresentation(
        verdict: VerdictColor,
        severity: SeverityClass,
        action: GateAction,
        findings: [ReasonFinding],
        audience: AudienceProfile,
        stealthMode: Bool
    ) -> DisplayPresentation {
        let badge = stealthMode ? audience.domain.stealthLabel : audience.domain.displayLabel

        if verdict == .green && action == .pass {
            let showUnknown = audience.domain == .unknown
            return DisplayPresentation(
                stealthMode: stealthMode,
                dotStyle: showUnknown ? "neutral" : "hidden",
                chipText: showUnknown ? (stealthMode ? "·" : "?") : "",
                headline: "",
                subline: nil,
                audienceBadge: badge
            )
        }

        let primary = findings.first?.code

        if stealthMode {
            // Office Stealth Mode: never display emotional, personal, or embarrassing words on screen
            let dotStyle: String = (severity >= .c2) ? "muted_alert" : "neutral"
            switch action {
            case .holdBurstNewline:
                return DisplayPresentation(
                    stealthMode: true,
                    dotStyle: "neutral",
                    chipText: "combine · ⏎⏎",
                    headline: "combine draft",
                    subline: "⏎ newline · ⏎⏎ send · ⌘J tighten",
                    audienceBadge: badge
                )
            case .offerWaitDecision:
                return DisplayPresentation(
                    stealthMode: true,
                    dotStyle: "neutral",
                    chipText: "defer?",
                    headline: "hold or reply later",
                    subline: "waiting is an option",
                    audienceBadge: badge
                )
            case .interceptHardC3:
                return DisplayPresentation(
                    stealthMode: true,
                    dotStyle: "muted_alert",
                    chipText: "review",
                    headline: "review phrasing",
                    subline: "edit before sending",
                    audienceBadge: badge
                )
            case .interceptPanel:
                return DisplayPresentation(
                    stealthMode: true,
                    dotStyle: dotStyle,
                    chipText: stealthLabel(for: primary),
                    headline: stealthLabel(for: primary),
                    subline: "Tab alt · ⏎ apply · Esc keep",
                    audienceBadge: badge
                )
            case .warnChip, .pass:
                return DisplayPresentation(
                    stealthMode: true,
                    dotStyle: "neutral",
                    chipText: stealthLabel(for: primary),
                    headline: stealthLabel(for: primary),
                    subline: nil,
                    audienceBadge: badge
                )
            }
        }

        // Normal Mode: crisp, specific, zero sermon
        let dotStyle: String = (verdict == .red) ? "red" : "amber"
        let (headline, subline) = normalText(for: primary, findings: findings, action: action)
        return DisplayPresentation(
            stealthMode: false,
            dotStyle: dotStyle,
            chipText: headline,
            headline: headline,
            subline: subline,
            audienceBadge: badge
        )
    }

    private static func stealthLabel(for code: ReasonCode?) -> String {
        switch code {
        case .burstN: return "combine · ⏎⏎"
        case .badTiming: return "check timing"
        case .decisionPressure, .prematureCommitment: return "defer / buy time"
        case .capsExcess, .exclaimExcess, .registerInformal: return "polish tone"
        case .lengthOver, .runOn, .topicMix: return "tighten"
        case .slurGroup: return "review phrasing"
        case .riskyAttachment: return "check attachment"
        default: return "tighten tone"
        }
    }

    private static func normalText(for code: ReasonCode?, findings: [ReasonFinding], action: GateAction) -> (String, String?) {
        if action == .holdBurstNewline {
            let detail = findings.first(where: { $0.code == .burstN })?.detail ?? "3rd in a row"
            return ("\(detail) · held", "⏎ adds line · ⏎⏎ sends · ⌘J condenses")
        }
        switch code {
        case .slurGroup:
            return ("Hard-listed term detected", "What's your actual point? Edit, park (⌘P), or wait 10s.")
        case .escalationVsCalm:
            return ("Other side is calm; this escalates", "Trim the edge, keep the point.")
        case .ignoredDeescalation:
            return ("They tried to cool it down", "Match their pace or pause.")
        case .insultPerson, .provocation, .threat, .dehumanize:
            return ("Personal jab undermines your point", "Keep the stance, drop the attack.")
        case .decisionPressure:
            return ("Put on the spot — waiting is an option", "Act now, send a buy-time reply, or park it.")
        case .prematureCommitment:
            return ("Fast commitment — sure you don't want to wait?", "Buy time or log as a pending decision.")
        case .riskyAttachment:
            return ("Attachment right after a heated exchange", "Double-check before dropping it.")
        case .badTiming:
            let detail = findings.first(where: { $0.code == .badTiming })?.detail ?? "off-hours"
            return ("Work chat (\(detail))", "No rush? Say so, or schedule it.")
        case .capsExcess:
            return ("Heavy caps read as shouting", nil)
        case .exclaimExcess:
            return ("Extra exclamation marks for this room", nil)
        case .registerInformal, .personalInviteOffContext:
            return ("Tone is looser than this room's envelope", nil)
        case .sloganBinary, .moralHighGround, .rightsShield:
            return ("Reads like a defensive slogan", "Answer the specific point instead.")
        case .lengthOver, .runOn:
            return ("Long draft for this audience", "⌘J to tighten without losing substance.")
        default:
            return ("Check tone for this room", nil)
        }
    }

    /// Natural, non-robotic "buy time" defaults in PT-BR, ES, or EN when no LLM is reachable yet.
    public static func defaultBuyTimeReply(draft: String, audience: AudienceProfile) -> String {
        switch detectLanguage(draft) {
        case "pt":
            return audience.riskTier == .high
                ? "Deixa eu olhar isso com calma e te retorno ainda hoje/amanhã."
                : "Vou pensar com calma nisso e já te respondo."
        case "es":
            return audience.riskTier == .high
                ? "Déjame revisarlo con calma y te confirmo entre hoy y mañana."
                : "Lo pienso un momento con calma y te respondo ahora."
        default:
            return audience.riskTier == .high
                ? "Let me look this over properly and get back to you shortly."
                : "Let me think on this for a bit and get back to you."
        }
    }

    public static func detectLanguage(_ text: String) -> String {
        let norm = SecondBrainRAG.normalize(text)
        let words = Set(norm.components(separatedBy: CharacterSet.alphanumerics.inverted))

        let ptMarkers: Set<String> = [
            "nao", "voce", "pra", "entao", "aqui", "isso", "amanha", "hoje", "obrigado",
            "beleza", "deixa", "faco", "pode", "tambem", "comigo", "preciso", "fechamos",
            "garanto", "entrego", "ainda", "agora", "olhar", "calma", "valor", "segunda"
        ]
        let esMarkers: Set<String> = [
            "necesito", "puedes", "manana", "hoy", "gracias", "entonces", "pero", "tambien",
            "ahora", "hacer", "hola", "vale", "listo", "estoy", "quiero", "bueno",
            "trato", "hecho", "mismo", "garantizo", "cerramos", "revisar", "todavia",
            "tengo", "puedo", "claro", "dale", "presupuesto", "confirmo", "costos", "falta"
        ]

        let ptScore = words.intersection(ptMarkers).count + (text.contains("ã") || text.contains("õ") || text.contains("ç") ? 2 : 0)
        let esScore = words.intersection(esMarkers).count + (text.contains("ñ") || text.contains("¿") || text.contains("¡") ? 2 : 0)

        if ptScore >= 2 && ptScore > esScore { return "pt" }
        if esScore >= 2 && esScore > ptScore { return "es" }
        if ptScore >= 1 && esScore == 0 { return "pt" }
        if esScore >= 1 && ptScore == 0 { return "es" }
        return "en"
    }

    public static func looksPortuguese(_ text: String) -> Bool {
        detectLanguage(text) == "pt"
    }
}
