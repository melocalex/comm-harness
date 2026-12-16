import Foundation

/// In-memory-only redaction session. Maps redacted tokens back to original values in RAM.
public struct RedactionResult: Sendable {
    public let redactedText: String
    public let containsSecret: Bool
    public let replacements: [(placeholder: String, original: String)]

    public func restore(_ text: String) -> String {
        var out = text
        for pair in replacements {
            let allowed = redactedText.components(separatedBy: pair.placeholder).count - 1
            let actual = out.components(separatedBy: pair.placeholder).count - 1
            guard actual <= allowed else { continue }
            out = out.replacingOccurrences(of: pair.placeholder, with: pair.original)
        }
        return out
    }
}

public enum PrivacyRedactor {
    private static let secretPatterns: [String] = [
        #"sk-[A-Za-z0-9_\-]{16,}"#,
        #"sk-or-v1-[A-Za-z0-9]{16,}"#,
        #"gh[pousr]_[A-Za-z0-9]{20,}"#,
        #"AIza[0-9A-Za-z_\-]{25,}"#,
        #"xox[baprs]-[0-9A-Za-z\-]{10,}"#,
        #"AKIA[0-9A-Z]{16}"#,
        #"eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}"#,
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#,
        #"(?i)bearer\s+[A-Za-z0-9\-._~+/]+=*"#
    ]

    private static let piiPatterns: [(label: String, pattern: String)] = [
        ("EMAIL", #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#),
        ("PHONE", #"(?:\+?\d{1,3}[\s\-]?)?(?:\(?\d{2,3}\)?[\s\-]?)?\d{4,5}[\s\-]\d{4}"#),
        ("DOC_ID", #"\b\d{3}\.\d{3}\.\d{3}-\d{2}\b"#)
    ]

    public static func containsSecret(_ text: String) -> Bool {
        for pattern in secretPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
                return true
            }
        }
        return false
    }

    public static func redact(_ text: String, knownNames: [String] = []) -> RedactionResult {
        var current = text
        var replacements: [(String, String)] = []
        var counter = 1
        var foundSecret = false

        // 1. Fail-closed secret check & masking
        for pattern in secretPatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let matches = regex.matches(in: current, range: NSRange(current.startIndex..., in: current))
            if !matches.isEmpty {
                foundSecret = true
                for match in matches.reversed() {
                    guard let range = Range(match.range, in: current) else { continue }
                    let orig = String(current[range])
                    let placeholder = "[SECRET_\(counter)]"
                    counter += 1
                    replacements.append((placeholder, orig))
                    current.replaceSubrange(range, with: placeholder)
                }
            }
        }

        // 2. Emails, phone numbers, IDs (before names so local-parts of emails aren't split)
        for (label, pattern) in piiPatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let matches = regex.matches(in: current, range: NSRange(current.startIndex..., in: current))
            for match in matches.reversed() {
                guard let range = Range(match.range, in: current) else { continue }
                let orig = String(current[range])
                let placeholder = "[\(label)_\(counter)]"
                counter += 1
                replacements.append((placeholder, orig))
                current.replaceSubrange(range, with: placeholder)
            }
        }

        // 3. Known participant names -> [P1], [P2] (each unique matched casing gets its own lossless placeholder)
        let cleanNames = Set(knownNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.count >= 3 })
            .sorted { $0.count > $1.count }
        var personIdx = 1
        for name in cleanNames {
            let escaped = NSRegularExpression.escapedPattern(for: name)
            if let regex = try? NSRegularExpression(pattern: #"(?i)\b"# + escaped + #"\b"#) {
                let matches = regex.matches(in: current, range: NSRange(current.startIndex..., in: current))
                for match in matches.reversed() {
                    guard let range = Range(match.range, in: current) else { continue }
                    let orig = String(current[range])
                    let placeholder = "[P\(personIdx)]"
                    personIdx += 1
                    replacements.append((placeholder, orig))
                    current.replaceSubrange(range, with: placeholder)
                }
            }
        }

        return RedactionResult(redactedText: current, containsSecret: foundSecret, replacements: replacements)
    }
}
