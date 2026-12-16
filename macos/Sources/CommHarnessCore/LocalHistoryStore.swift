import CryptoKit
import Foundation

/// Encrypted local-only store for imported history examples and scoped style retrieval (M1).
/// Stored outside synced plaintext vaults (~/.local/share/cguard-history by default) with AES-256-GCM encryption.
/// Never dumps raw transcripts into the portable plaintext Second Brain vault.
public final class LocalHistoryStore: @unchecked Sendable {
    public let storeDirectory: URL
    private let encryptedDataURL: URL
    private let keyURL: URL
    private let fm = FileManager.default
    private let lock = NSLock()

    private struct StoreBlob: Codable {
        var schemaVersion: Int = 1
        var messages: [String: NormalizedHistoryMessage] = [:]
        var lastImportBySource: [String: Date] = [:]
    }

    private var blob: StoreBlob = StoreBlob()

    public init(storeDirectory: URL? = nil) throws {
        let base = storeDirectory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/share/cguard-history", isDirectory: true)
        self.storeDirectory = base
        self.encryptedDataURL = base.appendingPathComponent("history.enc.json")
        self.keyURL = base.appendingPathComponent("local-store.key")
        try ensureDirectory()
        try loadEncrypted()
    }

    private func ensureDirectory() throws {
        if !fm.fileExists(atPath: storeDirectory.path) {
            try fm.createDirectory(at: storeDirectory, withIntermediateDirectories: true)
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: storeDirectory.path)
        }
    }

    private func loadOrCreateKey() throws -> SymmetricKey {
        if fm.fileExists(atPath: keyURL.path),
           let raw = try? Data(contentsOf: keyURL),
           raw.count == 32 {
            return SymmetricKey(data: raw)
        }
        let key = SymmetricKey(size: .bits256)
        let bytes = key.withUnsafeBytes { Data($0) }
        try bytes.write(to: keyURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
        return key
    }

    private func loadEncrypted() throws {
        guard fm.fileExists(atPath: encryptedDataURL.path) else {
            blob = StoreBlob()
            return
        }
        let key = try loadOrCreateKey()
        let raw = try Data(contentsOf: encryptedDataURL)
        let sealed = try AES.GCM.SealedBox(combined: raw)
        let plaintext = try AES.GCM.open(sealed, using: key)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        blob = try dec.decode(StoreBlob.self, from: plaintext)
    }

    private func saveEncrypted() throws {
        let key = try loadOrCreateKey()
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let plaintext = try enc.encode(blob)
        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else {
            throw NSError(domain: "CGuard.HistoryStore", code: 500, userInfo: [NSLocalizedDescriptionKey: "Failed to seal history store"])
        }
        try combined.write(to: encryptedDataURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: encryptedDataURL.path)
    }

    // MARK: - Commit, Cancel, Pin/Reject, Purge

    /// Commits a previewed import. If `cancelled` is true, discards without mutating stored state.
    public func commit(preview: HistoryImportPreview, cancelled: Bool = false) throws -> HistoryCommitResult {
        if cancelled {
            return HistoryCommitResult(
                source: preview.source,
                accountId: preview.accountId,
                inserted: 0,
                updated: 0,
                withdrawnRemoved: 0,
                duplicatesSkipped: 0,
                cancelled: true,
                committedAt: Date()
            )
        }

        lock.lock()
        defer { lock.unlock() }

        var inserted = 0
        var updated = 0
        var withdrawnRemoved = 0
        var duplicatesSkipped = 0

        for msg in preview.messages {
            if msg.isDeleted {
                if blob.messages.removeValue(forKey: msg.id) != nil {
                    withdrawnRemoved += 1
                }
                continue
            }

            if let existing = blob.messages[msg.id] {
                if existing.text == msg.text && existing.isEdited == msg.isEdited && existing.visibility == msg.visibility {
                    duplicatesSkipped += 1
                } else {
                    var merged = msg
                    merged.pinned = existing.pinned
                    merged.rejected = existing.rejected
                    blob.messages[msg.id] = merged
                    updated += 1
                }
            } else {
                blob.messages[msg.id] = msg
                inserted += 1
            }
        }

        blob.lastImportBySource["\(preview.source.rawValue):\(preview.accountId)"] = Date()
        try saveEncrypted()

        return HistoryCommitResult(
            source: preview.source,
            accountId: preview.accountId,
            inserted: inserted,
            updated: updated,
            withdrawnRemoved: withdrawnRemoved,
            duplicatesSkipped: duplicatesSkipped,
            cancelled: false,
            committedAt: Date()
        )
    }

    public func setPinned(messageId: String, pinned: Bool) throws {
        lock.lock()
        defer { lock.unlock() }
        guard var msg = blob.messages[messageId] else { return }
        msg.pinned = pinned
        if pinned { msg.rejected = false }
        blob.messages[messageId] = msg
        try saveEncrypted()
    }

    public func setRejected(messageId: String, rejected: Bool) throws {
        lock.lock()
        defer { lock.unlock() }
        guard var msg = blob.messages[messageId] else { return }
        msg.rejected = rejected
        if rejected { msg.pinned = false }
        blob.messages[messageId] = msg
        try saveEncrypted()
    }

    public func purgeSource(_ source: HistorySourceKind, accountId: String? = nil) throws -> Int {
        lock.lock()
        defer { lock.unlock() }
        let before = blob.messages.count
        blob.messages = blob.messages.filter { _, msg in
            if msg.source != source { return true }
            if let accountId, msg.accountId != accountId { return true }
            return false
        }
        try saveEncrypted()
        return before - blob.messages.count
    }

    public func deleteConversation(accountId: String, conversationId: String) throws -> Int {
        lock.lock()
        defer { lock.unlock() }
        let before = blob.messages.count
        blob.messages = blob.messages.filter { _, msg in
            !(msg.accountId == accountId && msg.conversationId == conversationId)
        }
        try saveEncrypted()
        return before - blob.messages.count
    }

    public func allMessages(accountId: String? = nil) -> [NormalizedHistoryMessage] {
        lock.lock()
        defer { lock.unlock() }
        return blob.messages.values
            .filter { accountId == nil || $0.accountId == accountId }
            .sorted { $0.timestamp < $1.timestamp }
    }

    // MARK: - Scoped Style Retrieval (Zero Cross-Account Leakage, Incoming Never Returned as Alex's Output)

    public func retrieveStylePairs(
        accountId: String,
        scope: AccountIsolationScope,
        conversationId: String,
        visibility: ConversationVisibility,
        queryIncoming: String,
        language: String? = nil,
        limit: Int = 3
    ) -> [RetrievedStylePair] {
        lock.lock()
        let scopedMessages = blob.messages.values
            .filter {
                $0.accountId == accountId &&
                $0.scope == scope &&
                $0.conversationId == conversationId &&
                $0.visibility == visibility &&
                !$0.isDeleted
            }
            .sorted { $0.timestamp < $1.timestamp }
        lock.unlock()

        let queryTokens = tokenize(queryIncoming)
        var candidates: [RetrievedStylePair] = []

        for (idx, msg) in scopedMessages.enumerated() {
            // Strict rule: ONLY verified original outgoing messages are positive style samples
            guard msg.direction == .outgoing,
                  msg.isEligibleStyleSample,
                  !msg.rejected,
                  !msg.isForwarded else {
                continue
            }

            // Find preceding incoming ask in the same conversation/thread
            let precedingIncoming = scopedMessages[..<idx].last { prev in
                prev.direction == .incoming &&
                (msg.threadId == nil || prev.threadId == nil || prev.threadId == msg.threadId) &&
                msg.timestamp.timeIntervalSince(prev.timestamp) <= 86_400
            }

            var score = 1.0
            if msg.pinned { score += 3.0 }
            if let language, msg.language == language || msg.language == "mixed" { score += 1.2 }

            let combinedTokens = tokenize((precedingIncoming?.text ?? "") + " " + msg.text)
            let overlap = queryTokens.intersection(combinedTokens).count
            score += Double(overlap) * 0.9

            // Recency boost
            let ageDays = max(0, Date().timeIntervalSince(msg.timestamp) / 86_400)
            score += max(0, 1.0 - min(ageDays, 90.0) / 90.0)

            candidates.append(RetrievedStylePair(
                incomingAsk: precedingIncoming?.text,
                myResponse: msg.text,
                timestamp: msg.timestamp,
                visibility: msg.visibility,
                language: msg.language,
                score: score,
                messageId: msg.id
            ))
        }

        // Return up to `limit` diverse, highest-scoring pairs
        var seenText: Set<String> = []
        var picked: [RetrievedStylePair] = []
        for item in candidates.sorted(by: { $0.score > $1.score }) {
            let norm = item.myResponse.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if seenText.contains(norm) { continue }
            seenText.insert(norm)
            picked.append(item)
            if picked.count >= limit { break }
        }
        return picked
    }

    /// Generates the "How I write here" preview before activation.
    public func styleProfilePreview(
        accountId: String,
        scope: AccountIsolationScope,
        conversationId: String,
        conversationTitle: String,
        visibility: ConversationVisibility
    ) -> StyleProfilePreview {
        lock.lock()
        let samples = blob.messages.values
            .filter {
                $0.accountId == accountId &&
                $0.scope == scope &&
                $0.conversationId == conversationId &&
                $0.visibility == visibility &&
                $0.direction == .outgoing &&
                $0.isEligibleStyleSample &&
                !$0.rejected &&
                !$0.isDeleted
            }
            .sorted { $0.timestamp < $1.timestamp }
        lock.unlock()

        let count = samples.count
        let confidence = count >= 8 ? "high" : (count >= 3 ? "medium" : "low")
        let avgLen = count == 0 ? 0 : samples.map(\.text.count).reduce(0, +) / count

        let langCounts = Dictionary(grouping: samples, by: \.language).mapValues(\.count)
        let dominantLang = langCounts.max(by: { $0.value < $1.value })?.key ?? "en"

        var traits: [String] = []
        if avgLen > 0 && avgLen <= 45 { traits.append("Concise short replies (avg \(avgLen) chars)") }
        else if avgLen > 45 { traits.append("Structured explanations (avg \(avgLen) chars)") }
        if visibility == .externalGroup || visibility == .emailGroup {
            traits.append("External / Leader register enforced")
        } else if visibility == .privateDM {
            traits.append("Direct 1:1 DM tone")
        }
        let lowercaseCount = samples.filter { $0.text.first?.isLowercase == true }.count
        if count > 0 && Double(lowercaseCount) / Double(count) >= 0.5 {
            traits.append("Lowercase casual openings")
        }

        let snippets = Array(samples.suffix(3).map(\.text))
        let preview = snippets.last ?? "Not enough history yet — using your default voice guide."

        return StyleProfilePreview(
            conversationId: conversationId,
            conversationTitle: conversationTitle,
            visibility: visibility,
            sampleCount: count,
            earliestDate: samples.first?.timestamp,
            latestDate: samples.last?.timestamp,
            confidence: confidence,
            avgCharLength: avgLen,
            dominantLanguage: dominantLang,
            traits: traits,
            supportingSnippets: snippets,
            examplePreview: preview
        )
    }

    private func tokenize(_ text: String) -> Set<String> {
        let folded = text.folding(options: .diacriticInsensitive, locale: .current).lowercased()
        let parts = folded.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 2 }
        return Set(parts)
    }
}
