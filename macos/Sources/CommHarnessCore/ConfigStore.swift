import Foundation

public final class ConfigStore: @unchecked Sendable {
    public let configDirectory: URL
    public let configFileURL: URL
    public let telemetryFileURL: URL

    private let fm = FileManager.default
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(configDirectory: URL? = nil) {
        let base = configDirectory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("comm-harness", isDirectory: true)
        self.configDirectory = base
        self.configFileURL = base.appendingPathComponent("config.json")
        self.telemetryFileURL = base.appendingPathComponent("telemetry.jsonl")

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public func ensureDirectories() throws {
        if !fm.fileExists(atPath: configDirectory.path) {
            try fm.createDirectory(at: configDirectory, withIntermediateDirectories: true)
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: configDirectory.path)
        }
    }

    public func loadConfig() -> AppConfig {
        var config: AppConfig
        if let data = try? Data(contentsOf: configFileURL),
           let decoded = try? decoder.decode(AppConfig.self, from: data) {
            config = decoded
        } else {
            config = AppConfig()
            try? saveConfig(config)
        }

        // Allow environment variables to override key/provider/model for quick setup
        let env = ProcessInfo.processInfo.environment
        if config.apiKey.isEmpty {
            if let key = env["OPENROUTER_API_KEY"], !key.isEmpty {
                config.provider = .openRouter
                config.apiKey = key
                config.baseURL = "https://openrouter.ai/api/v1"
                if config.model.isEmpty { config.model = "google/gemini-2.5-flash-lite" }
            } else if let key = env["GEMINI_API_KEY"], !key.isEmpty {
                config.provider = .gemini
                config.apiKey = key
                config.model = env["COMM_HARNESS_MODEL"] ?? "gemini-2.5-flash-lite"
            } else if let key = env["OPENAI_API_KEY"], !key.isEmpty {
                config.provider = .openAICompatible
                config.apiKey = key
                config.baseURL = env["OPENAI_BASE_URL"] ?? "https://api.openai.com/v1"
                config.model = env["COMM_HARNESS_MODEL"] ?? "gpt-4o-mini"
            }
        }
        if let customVault = env["COMM_HARNESS_VAULT"], !customVault.isEmpty {
            config.vaultPath = customVault
        }
        return config
    }

    public func saveConfig(_ config: AppConfig) throws {
        try ensureDirectories()
        let data = try encoder.encode(config)
        try data.write(to: configFileURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configFileURL.path)
    }

    public func appendTelemetry(_ event: TelemetryEvent) {
        try? ensureDirectories()
        let lineEncoder = JSONEncoder()
        lineEncoder.dateEncodingStrategy = .iso8601
        guard let data = try? lineEncoder.encode(event),
              var line = String(data: data, encoding: .utf8) else { return }
        line.append("\n")
        if fm.fileExists(atPath: telemetryFileURL.path) {
            if let handle = try? FileHandle(forWritingTo: telemetryFileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(line.utf8))
            }
        } else {
            try? Data(line.utf8).write(to: telemetryFileURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: telemetryFileURL.path)
        }
    }

    public func loadTelemetry(days: Int = 7) -> [TelemetryEvent] {
        guard let raw = try? String(contentsOf: telemetryFileURL, encoding: .utf8) else { return [] }
        let cutoff = Date().addingTimeInterval(TimeInterval(-days * 86400))
        return raw.split(separator: "\n").compactMap { line in
            guard let data = line.data(using: .utf8),
                  let ev = try? decoder.decode(TelemetryEvent.self, from: data),
                  ev.timestamp >= cutoff else { return nil }
            return ev
        }
    }

    public func summarizeTelemetry(days: Int = 7) -> TelemetrySummary {
        let events = loadTelemetry(days: days)
        let clean = events.filter { $0.kind == "clean_send" }.count
        let rewrites = events.filter { $0.kind == "rewrite_accept" }.count
        let overrides = events.filter { $0.kind == "override" }.count
        let totalSends = max(0, clean + rewrites + overrides)
        let rate = totalSends > 0 ? Double(clean) / Double(totalSends) : 1.0
        return TelemetrySummary(
            totalEvents: events.count,
            cleanFirstReturns: clean,
            totalSends: totalSends,
            cleanFirstReturnRate: rate,
            burstsHeld: events.filter { $0.kind == "burst_hold" }.count,
            rewritesAccepted: rewrites,
            overrides: overrides,
            waitsChosen: events.filter { $0.kind == "decision_wait" }.count,
            panics: events.filter { $0.kind == "panic" }.count,
            falsePositives: events.filter { $0.kind == "false_positive" }.count
        )
    }
}
