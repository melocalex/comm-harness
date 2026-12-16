import Foundation

/// Offline, zero-dependency hybrid RAG over the portable Second Brain Vault.
/// Combines BM25 token scoring + character 3-gram cosine similarity + room/domain/recency boosts.
public struct SecondBrainRAG: Sendable {
    private struct IndexedDoc: Sendable {
        let id: String
        let sourceType: String
        let title: String
        let body: String
        let tags: [String]
        let entityKey: String?
        let domain: Domain?
        let importance: Double
        let isPendingDecision: Bool
        let tokens: [String]
        let tokenCounts: [String: Int]
        let trigrams: [String: Double]
    }

    private let docs: [IndexedDoc]
    private let avgDocLength: Double
    private let idf: [String: Double]

    public init(vault: SecondBrainVault) {
        var built: [IndexedDoc] = []

        for mem in vault.loadMemories() {
            let text = "\(mem.title) \(mem.content) \(mem.tags.joined(separator: " "))"
            built.append(Self.makeDoc(
                id: mem.id,
                sourceType: "memory",
                title: mem.title,
                body: mem.content,
                tags: mem.tags + [mem.kind.rawValue],
                entityKey: mem.entityKey,
                domain: mem.domain,
                importance: Double(mem.importance) / 5.0,
                isPendingDecision: false,
                searchableText: text
            ))
        }

        for dec in vault.loadDecisions() {
            let outcomePart = dec.outcome.map { " | Outcome: \($0)" } ?? ""
            let body = "\(dec.situation) | Choice: \(dec.choice.rawValue) (\(dec.status.rawValue)). \(dec.reasoning)\(outcomePart)"
            let text = "\(dec.title) \(body) \(dec.tags.joined(separator: " "))"
            built.append(Self.makeDoc(
                id: dec.id,
                sourceType: "decision",
                title: dec.title,
                body: body,
                tags: dec.tags + [dec.choice.rawValue, dec.status.rawValue],
                entityKey: dec.entityKey,
                domain: dec.domain,
                importance: 0.85,
                isPendingDecision: dec.status == .open || dec.status == .waiting,
                searchableText: text
            ))
        }

        for loop in vault.loadOpenLoops() {
            let resPart = loop.resolutionNote.map { " | Resolution: \($0)" } ?? ""
            let statusLabel = loop.status == .solved ? "SOLVED" : (loop.status == .waiting ? "WAITING" : "TODO")
            let body = "[\(loop.area.rawValue.uppercased()) · \(statusLabel)] With \(loop.personOrRoom): \(loop.details)\(resPart)"
            let text = "\(loop.title) \(loop.personOrRoom) \(body) \(loop.tags.joined(separator: " "))"
            built.append(Self.makeDoc(
                id: loop.id,
                sourceType: loop.status == .solved ? "solved" : "todo",
                title: "\(loop.title) (\(loop.personOrRoom))",
                body: body,
                tags: loop.tags + [loop.area.rawValue, loop.status.rawValue, loop.personOrRoom],
                entityKey: loop.entityKey,
                domain: loop.area == .love ? .partner : (loop.area == .personal ? .closeFriend : .workInternal),
                importance: loop.status == .solved ? 0.55 : 0.95,
                isPendingDecision: loop.status != .solved,
                searchableText: text
            ))
        }

        let voice = vault.loadVoiceMarkdown().trimmingCharacters(in: .whitespacesAndNewlines)
        if !voice.isEmpty {
            built.append(Self.makeDoc(
                id: "voice-guide",
                sourceType: "voice",
                title: "My Voice & Principles",
                body: voice,
                tags: ["voice", "style", "principles"],
                entityKey: nil,
                domain: nil,
                importance: 0.6,
                isPendingDecision: false,
                searchableText: voice
            ))
        }

        for file in vault.loadDocFiles() {
            let chunks = Self.chunkMarkdown(file.content, filename: file.filename)
            for (idx, chunk) in chunks.enumerated() {
                built.append(Self.makeDoc(
                    id: "doc:\(file.filename)#\(idx)",
                    sourceType: "doc",
                    title: "\(file.filename) (\(chunk.heading))",
                    body: chunk.body,
                    tags: ["doc", file.filename],
                    entityKey: nil,
                    domain: nil,
                    importance: 0.65,
                    isPendingDecision: false,
                    searchableText: "\(chunk.heading) \(chunk.body)"
                ))
            }
        }

        self.docs = built
        let totalLen = built.reduce(0) { $0 + $1.tokens.count }
        self.avgDocLength = built.isEmpty ? 1.0 : max(1.0, Double(totalLen) / Double(built.count))

        var df: [String: Int] = [:]
        for doc in built {
            for tok in Set(doc.tokens) {
                df[tok, default: 0] += 1
            }
        }
        let n = Double(max(1, built.count))
        var computedIdf: [String: Double] = [:]
        for (tok, count) in df {
            computedIdf[tok] = log((n - Double(count) + 0.5) / (Double(count) + 0.5) + 1.0)
        }
        self.idf = computedIdf
    }

    public func search(
        query: String,
        entityKey: String? = nil,
        domain: Domain? = nil,
        limit: Int = 5
    ) -> [RetrievedMemory] {
        let qTokens = Self.tokenize(query)
        let qTrigrams = Self.trigramVector(Self.normalize(query))

        let k1 = 1.5
        let b = 0.75

        var scored: [(IndexedDoc, Double)] = []
        for doc in docs {
            // Scope before scoring. Global vault search remains available outside a chat.
            if let entityKey {
                guard !entityKey.isEmpty, doc.entityKey == entityKey else { continue }
                if let domain, let source = doc.domain, domain != source { continue }
            }
            // 1. BM25 score
            var bm25 = 0.0
            let dl = Double(max(1, doc.tokens.count))
            for tok in Set(qTokens) {
                guard let tf = doc.tokenCounts[tok], tf > 0 else { continue }
                let termIdf = idf[tok] ?? 0.5
                let num = Double(tf) * (k1 + 1.0)
                let den = Double(tf) + k1 * (1.0 - b + b * (dl / avgDocLength))
                bm25 += termIdf * (num / den)
            }

            // 2. Trigram cosine similarity (handles Portuguese/English morphology & typos)
            let cosine = Self.cosineSimilarity(qTrigrams, doc.trigrams)

            // 3. Context boosts (exact person/channel, domain, pending decision, importance)
            var boost = 0.0
            if let ek = entityKey, let dek = doc.entityKey, !ek.isEmpty, ek.lowercased() == dek.lowercased() {
                boost += 2.2
            }
            if let dom = domain, let ddom = doc.domain, dom == ddom {
                boost += 0.65
            }
            if doc.isPendingDecision {
                boost += 0.4
            }

            let combined = (bm25 * 0.65) + (cosine * 2.0) + boost + (doc.importance * 0.15)
            // Require at least some lexical/trigram signal OR exact entityKey match
            let hasRelevance = bm25 > 0.01 || cosine > 0.08 || (entityKey != nil && doc.entityKey == entityKey)
            if hasRelevance {
                scored.append((doc, combined))
            }
        }

        return scored
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .map { doc, score in
                let excerpt = doc.body.count > 260 ? String(doc.body.prefix(257)) + "..." : doc.body
                return RetrievedMemory(
                    id: doc.id,
                    sourceType: doc.sourceType,
                    title: doc.title,
                    excerpt: excerpt,
                    score: (score * 1000).rounded() / 1000,
                    tags: doc.tags
                )
            }
    }

    // MARK: - Helpers

    private static func makeDoc(
        id: String,
        sourceType: String,
        title: String,
        body: String,
        tags: [String],
        entityKey: String?,
        domain: Domain?,
        importance: Double,
        isPendingDecision: Bool,
        searchableText: String
    ) -> IndexedDoc {
        let tokens = tokenize(searchableText)
        var counts: [String: Int] = [:]
        for t in tokens { counts[t, default: 0] += 1 }
        return IndexedDoc(
            id: id,
            sourceType: sourceType,
            title: title,
            body: body,
            tags: tags,
            entityKey: entityKey,
            domain: domain,
            importance: importance,
            isPendingDecision: isPendingDecision,
            tokens: tokens,
            tokenCounts: counts,
            trigrams: trigramVector(normalize(searchableText))
        )
    }

    static func normalize(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func tokenize(_ text: String) -> [String] {
        let norm = normalize(text)
        let stopWords: Set<String> = [
            "the", "and", "for", "with", "that", "this", "from", "are", "was", "have", "has", "not", "but", "you", "your",
            "que", "com", "para", "uma", "por", "nao", "mais", "como", "mas", "dos", "das", "nos", "nas", "isso", "este", "esta",
            "con", "una", "pero", "los", "las", "del", "eso", "esto", "muy", "sin", "sobre", "entre", "tambien", "todo"
        ]
        return norm
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 && !stopWords.contains($0) }
    }

    private static func trigramVector(_ text: String) -> [String: Double] {
        let cleaned = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let chars = Array(cleaned)
        guard chars.count >= 3 else { return [:] }
        var counts: [String: Double] = [:]
        for i in 0...(chars.count - 3) {
            let tri = String(chars[i..<(i + 3)])
            counts[tri, default: 0] += 1.0
        }
        let norm = sqrt(counts.values.reduce(0.0) { $0 + $1 * $1 })
        guard norm > 0 else { return [:] }
        return counts.mapValues { $0 / norm }
    }

    private static func cosineSimilarity(_ a: [String: Double], _ b: [String: Double]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0.0 }
        let (smaller, larger) = a.count <= b.count ? (a, b) : (b, a)
        var dot = 0.0
        for (k, v) in smaller {
            if let ov = larger[k] {
                dot += v * ov
            }
        }
        return dot
    }

    private static func chunkMarkdown(_ content: String, filename: String) -> [(heading: String, body: String)] {
        var chunks: [(String, String)] = []
        var currentHeading = filename
        var currentLines: [String] = []

        for line in content.split(separator: "\n", omittingEmptySubsequences: false) {
            let s = String(line)
            if s.hasPrefix("#") {
                let body = currentLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !body.isEmpty {
                    chunks.append((currentHeading, body))
                }
                currentHeading = s.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
                currentLines = []
            } else {
                currentLines.append(s)
            }
        }
        let tail = currentLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            chunks.append((currentHeading, tail))
        }
        return chunks
    }
}
