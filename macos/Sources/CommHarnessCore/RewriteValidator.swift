import Foundation

public struct RewriteValidationOutcome: Sendable {
    public let passed: Bool
    public let reasons: [String]
}

/// Deterministic anti-robotic human-voice invariants.
/// Rejects corporate AI-slop, length inflation, dropped anchors, or unwanted language switches.
public enum RewriteValidator {
    private static let roboticClichés: [String] = [
        // English AI/PR-slop
        "i understand your frustration",
        "thank you for bringing this to my attention",
        "thank you for sharing your perspective",
        "i appreciate your patience",
        "let's align on",
        "moving forward,",
        "hope this helps",
        "i hope this email finds you well",
        "i hope this finds you well",
        "best regards",
        "kind regards",
        "great question",
        "i'd be happy to",
        "please do not hesitate to",
        "please don't hesitate",
        "delve into",
        "foster a collaborative",
        "happy to circle back",
        "per my last",
        "i hear your concern",
        // Portuguese AI/PR-slop
        "compreendo sua frustracao",
        "agradeço sua compreensao",
        "agradeco sua compreensao",
        "obrigado por trazer isso",
        "espero que isso ajude",
        "espero que esteja bem",
        "conforme alinhado",
        "conforme conversado",
        "vamos alinhar nossas expectativas",
        "fico a disposicao",
        "atenciosamente",
        "sem mais para o momento",
        "gostaria de expressar",
        // Spanish AI/PR-slop
        "entiendo tu frustracion",
        "comprendo tu frustracion",
        "gracias por traer esto a mi atencion",
        "espero que esto te ayude",
        "espero que esto ayude",
        "espero que estes bien",
        "saludos cordiales",
        "quedo a tu entera disposicion",
        "quedo a disposicion",
        "alineemos nuestras expectativas",
        "agradecemos tu paciencia",
        "no dudes en contactarme"
    ]

    public static func validate(
        original: String,
        rewritten: String,
        mode: String,
        hardBlocklist: [String] = []
    ) -> RewriteValidationOutcome {
        let origTrim = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let rewTrim = rewritten.trimmingCharacters(in: .whitespacesAndNewlines)
        var reasons: [String] = []

        if rewTrim.isEmpty {
            reasons.append("empty_rewrite")
            return RewriteValidationOutcome(passed: false, reasons: reasons)
        }

        if mode != "buy_time" && rewTrim == origTrim {
            reasons.append("no_change")
        }

        // 1. Reject robotic clichés that weren't in the user's original draft
        let normOrig = SecondBrainRAG.normalize(origTrim)
        let normRew = SecondBrainRAG.normalize(rewTrim)
        for phrase in roboticClichés {
            let normPhrase = SecondBrainRAG.normalize(phrase)
            if normRew.contains(normPhrase) && !normOrig.contains(normPhrase) {
                reasons.append("robotic_cliche:\(phrase)")
            }
        }

        // 2. Reject AI-style em-dash / en-dash when the user didn't use them
        if !origTrim.contains("—") && !origTrim.contains("–") && (rewTrim.contains("—") || rewTrim.contains("–")) {
            reasons.append("em_dash_ai_style")
        }

        // 3. Reject length inflation (for minimal_edit and condense)
        if mode == "minimal_edit" {
            let maxLen = Int(Double(origTrim.count) * 1.35) + 28
            if rewTrim.count > maxLen {
                reasons.append("length_bloat")
            }
        } else if mode == "condense" {
            if rewTrim.count > origTrim.count + 20 {
                reasons.append("condense_not_shorter")
            }
        }

        // 4. Reject if hard-blocklisted term survived into rewrite
        for term in hardBlocklist {
            let normTerm = SecondBrainRAG.normalize(term.trimmingCharacters(in: .whitespacesAndNewlines))
            if !normTerm.isEmpty && normRew.contains(normTerm) {
                reasons.append("kept_hard_term")
            }
        }

        // 5. Preserve URLs and @mentions in minimal_edit
        if mode == "minimal_edit" {
            for mention in extractMatches(pattern: #"@[A-Za-z0-9._\-]+"#, in: origTrim) {
                if !rewTrim.contains(mention) {
                    reasons.append("dropped_mention:\(mention)")
                }
            }
            for url in extractMatches(pattern: #"https?://\S+"#, in: origTrim) {
                if !rewTrim.contains(url) {
                    reasons.append("dropped_url")
                }
            }
        }

        return RewriteValidationOutcome(passed: reasons.isEmpty, reasons: reasons)
    }

    /// Computes minimal word/sentence edit spans between original and rewritten for a clean inline diff.
    public static func computeEdits(original: String, rewritten: String) -> [TextEdit] {
        if original == rewritten { return [] }
        let origChars = Array(original)
        let rewChars = Array(rewritten)

        var prefixLen = 0
        while prefixLen < origChars.count && prefixLen < rewChars.count && origChars[prefixLen] == rewChars[prefixLen] {
            prefixLen += 1
        }

        var suffixLen = 0
        while suffixLen < (origChars.count - prefixLen)
                && suffixLen < (rewChars.count - prefixLen)
                && origChars[origChars.count - 1 - suffixLen] == rewChars[rewChars.count - 1 - suffixLen] {
            suffixLen += 1
        }

        let oldSlice = String(origChars[prefixLen..<(origChars.count - suffixLen)])
        let newSlice = String(rewChars[prefixLen..<(rewChars.count - suffixLen)])
        return [TextEdit(oldText: oldSlice, newText: newSlice)]
    }

    private static func extractMatches(pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]) }
        }
    }
}
