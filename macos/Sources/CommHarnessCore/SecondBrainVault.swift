import Foundation

public struct VaultMergeSummary: Codable, Sendable, Equatable {
    public var profilesAdded: Int
    public var profilesUpdated: Int
    public var memoriesAdded: Int
    public var memoriesUpdated: Int
    public var decisionsAdded: Int
    public var decisionsUpdated: Int
    public var openLoopsAdded: Int
    public var openLoopsUpdated: Int
}

/// Portable, plain-text Second Brain vault (JSONL + Markdown).
/// Syncs cleanly across any machine via Git, iCloud Drive, Syncthing, or JSON bundle export/import.
public final class SecondBrainVault: @unchecked Sendable {
    public let vaultURL: URL
    public let memoriesURL: URL
    public let decisionsURL: URL
    public let openLoopsURL: URL
    public let profilesURL: URL
    public let voiceURL: URL
    public let docsURL: URL

    private let fm = FileManager.default
    private let encoder: JSONEncoder
    private let lineEncoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(vaultPath: String) {
        let expanded = (vaultPath as NSString).expandingTildeInPath
        let base = URL(fileURLWithPath: expanded, isDirectory: true)
        self.vaultURL = base
        self.memoriesURL = base.appendingPathComponent("memories.jsonl")
        self.decisionsURL = base.appendingPathComponent("decisions.jsonl")
        self.openLoopsURL = base.appendingPathComponent("open_loops.jsonl")
        self.profilesURL = base.appendingPathComponent("profiles.json")
        self.voiceURL = base.appendingPathComponent("voice.md")
        self.docsURL = base.appendingPathComponent("docs", isDirectory: true)

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let lEnc = JSONEncoder()
        lEnc.outputFormatting = [.sortedKeys]
        lEnc.dateEncodingStrategy = .iso8601
        self.lineEncoder = lEnc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec

        try? ensureInitialized()
    }

    public func ensureInitialized() throws {
        if !fm.fileExists(atPath: vaultURL.path) {
            try fm.createDirectory(at: vaultURL, withIntermediateDirectories: true)
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: vaultURL.path)
        }
        if !fm.fileExists(atPath: docsURL.path) {
            try fm.createDirectory(at: docsURL, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: voiceURL.path) {
            let defaultVoice = """
            # Alex voice

            - Short, direct, warm and casual. Start with the ask or update.
            - In PT-BR chat prefer lowercase, no final period, and natural shortcuts like vc, q, pq, tb, hj, dps and oq.
            - Real acknowledgements include boa, blz, show, saquei, fechado and pode sim.
            - Use mano or gatão only with close peers. Keep external and executive messages clear and respectful.
            - No corporate filler, emoji, em-dashes, fake apologies, sign-offs or AI-sounding summaries.
            - Keep the user's actual stance. Waiting is always a valid option for rushed commitments.
            - For leader mode, combine bursts into one complete message with context, owner and next step.
            """
            try defaultVoice.write(to: voiceURL, atomically: true, encoding: .utf8)
        }
        if !fm.fileExists(atPath: memoriesURL.path) {
            let starter = MemoryItem(
                id: "starter-wait-principle",
                kind: .principle,
                title: "Wait is always an option",
                content: "When pressured for an immediate yes/no, scope commitment, or heated reply, pause and buy time instead of answering on impulse.",
                tags: ["decision", "wait", "impulse"],
                importance: 5
            )
            try saveMemories([starter])
        }
        if !fm.fileExists(atPath: decisionsURL.path) {
            try "".write(to: decisionsURL, atomically: true, encoding: .utf8)
        }
        if !fm.fileExists(atPath: openLoopsURL.path) {
            try "".write(to: openLoopsURL, atomically: true, encoding: .utf8)
        }
        if !fm.fileExists(atPath: profilesURL.path) {
            try saveProfiles([])
        }
    }

    // MARK: - Profiles

    public func loadProfiles() -> [AudienceProfile] {
        guard let data = try? Data(contentsOf: profilesURL),
              let profiles = try? decoder.decode([AudienceProfile].self, from: data) else {
            return []
        }
        return profiles
    }

    public func saveProfiles(_ profiles: [AudienceProfile]) throws {
        let sorted = profiles.sorted { $0.key < $1.key }
        let data = try encoder.encode(sorted)
        try data.write(to: profilesURL, options: .atomic)
    }

    public func upsertProfile(_ profile: AudienceProfile) throws {
        var all = loadProfiles()
        if let idx = all.firstIndex(where: { $0.key == profile.key }) {
            all[idx] = profile
        } else {
            all.append(profile)
        }
        try saveProfiles(all)
    }

    // MARK: - Memories (JSONL)

    public func loadMemories(includeDeleted: Bool = false) -> [MemoryItem] {
        guard let raw = try? String(contentsOf: memoriesURL, encoding: .utf8) else { return [] }
        let items: [MemoryItem] = raw.split(separator: "\n").compactMap { line in
            guard let data = line.data(using: .utf8) else { return nil }
            return try? decoder.decode(MemoryItem.self, from: data)
        }
        return includeDeleted ? items : items.filter { !$0.deleted }
    }

    public func saveMemories(_ items: [MemoryItem]) throws {
        let sorted = items.sorted { $0.createdAt < $1.createdAt }
        let lines = try sorted.compactMap { item -> String? in
            let data = try lineEncoder.encode(item)
            return String(data: data, encoding: .utf8)
        }
        let content = lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")
        try content.write(to: memoriesURL, atomically: true, encoding: .utf8)
    }

    public func upsertMemory(_ item: MemoryItem) throws {
        var all = loadMemories(includeDeleted: true)
        var updated = item
        updated.updatedAt = Date()
        if let idx = all.firstIndex(where: { $0.id == item.id }) {
            all[idx] = updated
        } else {
            all.append(updated)
        }
        try saveMemories(all)
    }

    // MARK: - Decisions (JSONL)

    public func loadDecisions() -> [DecisionRecord] {
        guard let raw = try? String(contentsOf: decisionsURL, encoding: .utf8) else { return [] }
        return raw.split(separator: "\n").compactMap { line in
            guard let data = line.data(using: .utf8) else { return nil }
            return try? decoder.decode(DecisionRecord.self, from: data)
        }
    }

    public func saveDecisions(_ records: [DecisionRecord]) throws {
        let sorted = records.sorted { $0.createdAt < $1.createdAt }
        let lines = try sorted.compactMap { rec -> String? in
            let data = try lineEncoder.encode(rec)
            return String(data: data, encoding: .utf8)
        }
        let content = lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")
        try content.write(to: decisionsURL, atomically: true, encoding: .utf8)
    }

    public func upsertDecision(_ record: DecisionRecord) throws {
        var all = loadDecisions()
        var updated = record
        updated.updatedAt = Date()
        if let idx = all.firstIndex(where: { $0.id == record.id }) {
            all[idx] = updated
        } else {
            all.append(updated)
        }
        try saveDecisions(all)
    }

    // MARK: - Open Loops / Solved Tracker (Work, Personal, Love)

    public func loadOpenLoops() -> [OpenLoopItem] {
        guard let raw = try? String(contentsOf: openLoopsURL, encoding: .utf8) else { return [] }
        return raw.split(separator: "\n").compactMap { line in
            guard let data = line.data(using: .utf8) else { return nil }
            return try? decoder.decode(OpenLoopItem.self, from: data)
        }
    }

    public func saveOpenLoops(_ items: [OpenLoopItem]) throws {
        let sorted = items.sorted { $0.createdAt < $1.createdAt }
        let lines = try sorted.compactMap { item -> String? in
            let data = try lineEncoder.encode(item)
            return String(data: data, encoding: .utf8)
        }
        let content = lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")
        try content.write(to: openLoopsURL, atomically: true, encoding: .utf8)
    }

    public func upsertOpenLoop(_ item: OpenLoopItem) throws {
        var all = loadOpenLoops()
        var updated = item
        updated.updatedAt = Date()
        if let idx = all.firstIndex(where: { $0.id == item.id }) {
            all[idx] = updated
        } else {
            all.append(updated)
        }
        try saveOpenLoops(all)
    }

    // MARK: - Voice & Docs

    public func loadVoiceMarkdown() -> String {
        (try? String(contentsOf: voiceURL, encoding: .utf8)) ?? ""
    }

    public func saveVoiceMarkdown(_ text: String) throws {
        try text.write(to: voiceURL, atomically: true, encoding: .utf8)
    }

    public func loadDocFiles() -> [(filename: String, content: String)] {
        guard let entries = try? fm.contentsOfDirectory(at: docsURL, includingPropertiesForKeys: nil) else {
            return []
        }
        return entries
            .filter { ["md", "txt"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                guard let content = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                return (url.lastPathComponent, content)
            }
    }

    // MARK: - Multi-Machine Portable Export / Merge-Import

    public func exportBundle() -> PortableVaultBundle {
        PortableVaultBundle(
            profiles: loadProfiles(),
            memories: loadMemories(includeDeleted: true),
            decisions: loadDecisions(),
            openLoops: loadOpenLoops(),
            voiceMarkdown: loadVoiceMarkdown()
        )
    }

    public func importAndMerge(_ incoming: PortableVaultBundle) throws -> VaultMergeSummary {
        var summary = VaultMergeSummary(
            profilesAdded: 0, profilesUpdated: 0,
            memoriesAdded: 0, memoriesUpdated: 0,
            decisionsAdded: 0, decisionsUpdated: 0,
            openLoopsAdded: 0, openLoopsUpdated: 0
        )

        // Merge profiles: user-pinned profiles are never overwritten by inferred ones; newer updatedAt wins otherwise
        var localProfiles = Dictionary(uniqueKeysWithValues: loadProfiles().map { ($0.key, $0) })
        for inc in incoming.profiles {
            if let cur = localProfiles[inc.key] {
                if cur.source == .user && inc.source != .user {
                    continue
                }
                if inc.updatedAt > cur.updatedAt {
                    localProfiles[inc.key] = inc
                    summary.profilesUpdated += 1
                }
            } else {
                localProfiles[inc.key] = inc
                summary.profilesAdded += 1
            }
        }
        try saveProfiles(Array(localProfiles.values))

        // Merge memories by ID (newer updatedAt wins, preserving tombstones)
        var localMemories = Dictionary(uniqueKeysWithValues: loadMemories(includeDeleted: true).map { ($0.id, $0) })
        for inc in incoming.memories {
            if let cur = localMemories[inc.id] {
                if inc.updatedAt > cur.updatedAt {
                    localMemories[inc.id] = inc
                    summary.memoriesUpdated += 1
                }
            } else {
                localMemories[inc.id] = inc
                summary.memoriesAdded += 1
            }
        }
        try saveMemories(Array(localMemories.values))

        // Merge decisions by ID (newer updatedAt wins)
        var localDecisions = Dictionary(uniqueKeysWithValues: loadDecisions().map { ($0.id, $0) })
        for inc in incoming.decisions {
            if let cur = localDecisions[inc.id] {
                if inc.updatedAt > cur.updatedAt {
                    localDecisions[inc.id] = inc
                    summary.decisionsUpdated += 1
                }
            } else {
                localDecisions[inc.id] = inc
                summary.decisionsAdded += 1
            }
        }
        try saveDecisions(Array(localDecisions.values))

        // Merge open loops (work / personal / love — solved vs open) by ID
        var localLoops = Dictionary(uniqueKeysWithValues: loadOpenLoops().map { ($0.id, $0) })
        for inc in incoming.openLoops {
            if let cur = localLoops[inc.id] {
                if inc.updatedAt > cur.updatedAt {
                    localLoops[inc.id] = inc
                    summary.openLoopsUpdated += 1
                }
            } else {
                localLoops[inc.id] = inc
                summary.openLoopsAdded += 1
            }
        }
        try saveOpenLoops(Array(localLoops.values))

        // Merge voice.md only if local is empty
        if loadVoiceMarkdown().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !incoming.voiceMarkdown.isEmpty {
            try saveVoiceMarkdown(incoming.voiceMarkdown)
        }

        return summary
    }
}
