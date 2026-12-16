import Foundation
import Network

/// Lightweight loopback-only HTTP/1.1 bridge (127.0.0.1) so the Chrome extension (Telegram/Slack/WhatsApp Web)
/// and local scripts share the exact same running Swift Core, LLM router, and Second Brain Vault.
public final class LocalHTTPBridge: @unchecked Sendable {
    private static let maxRequestBytes = 2 * 1024 * 1024
    private static let requestTimeout: TimeInterval = 15
    private let engine: HarnessEngine
    private let port: UInt16
    private let authToken: String
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "comm-harness.http-bridge")

    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    public var onReadScreenRequest: (@Sendable () async throws -> ParsedScreenLayout)?
    public var onLiveStatusRequest: (@Sendable () async -> LiveActiveStatus?)?
    public var onLiveApplyTextRequest: (@Sendable (String) async -> Bool)?
    public var onLiveRewriteRequest: (@Sendable (String) async -> RewriteResult?)?

    public init(engine: HarnessEngine, port: UInt16 = 48123, authToken: String = "") {
        self.engine = engine
        self.port = port
        self.authToken = authToken

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public func start() throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host("127.0.0.1"),
            port: NWEndpoint.Port(rawValue: port)!
        )
        let listener = try NWListener(using: params)
        listener.newConnectionHandler = { [weak self] conn in
            self?.handleConnection(conn)
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    public func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handleConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(Self.requestTimeout)) } catch { return }
            conn.cancel()
        }
        receiveRequest(conn: conn, buffer: Data(), timeout: timeout)
    }

    private func receiveRequest(conn: NWConnection, buffer: Data, timeout: Task<Void, Never>) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, isComplete, error in
            guard let self else { conn.cancel(); return }
            if error != nil {
                conn.cancel()
                return
            }
            var acc = buffer
            if let data { acc.append(data) }

            guard acc.count <= Self.maxRequestBytes else {
                conn.cancel()
                return
            }

            if let parsed = Self.parseHTTPRequest(acc) {
                timeout.cancel()
                Task {
                    let responseData = await self.route(parsed)
                    conn.send(content: responseData, completion: .contentProcessed { _ in
                        conn.cancel()
                    })
                }
            } else if isComplete {
                conn.cancel()
            } else {
                self.receiveRequest(conn: conn, buffer: acc, timeout: timeout)
            }
        }
    }

    struct ParsedRequest: Sendable {
        let method: String
        let path: String
        let query: [String: String]
        let headers: [String: String]
        let body: Data
    }

    static func parseHTTPRequest(_ data: Data) -> ParsedRequest? {
        guard let sepRange = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let headerData = data[..<sepRange.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let reqLine = lines.first else { return nil }
        let parts = reqLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let idx = line.firstIndex(of: ":") {
                let k = line[..<idx].trimmingCharacters(in: .whitespaces).lowercased()
                let v = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }
        }

        let bodyStart = sepRange.upperBound
        if headers["transfer-encoding"] != nil { return nil }
        guard let contentLength = Int(headers["content-length"] ?? "0"), contentLength >= 0 else { return nil }
        guard contentLength <= Self.maxRequestBytes else { return nil }
        if data.count - bodyStart < contentLength {
            return nil // wait for remaining bytes
        }
        let body = data[bodyStart..<(bodyStart + contentLength)]

        var path = rawTarget
        var query: [String: String] = [:]
        if let qIdx = rawTarget.firstIndex(of: "?") {
            path = String(rawTarget[..<qIdx])
            let qStr = String(rawTarget[rawTarget.index(after: qIdx)...])
            for pair in qStr.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                if kv.count == 2 {
                    let k = String(kv[0]).removingPercentEncoding ?? String(kv[0])
                    let v = String(kv[1]).removingPercentEncoding ?? String(kv[1])
                    query[k] = v
                }
            }
        }

        return ParsedRequest(method: method, path: path, query: query, headers: headers, body: Data(body))
    }

    private func route(_ req: ParsedRequest) async -> Data {
        if req.method == "OPTIONS" {
            return httpResponse(status: 204, body: Data(), origin: req.headers["origin"])
        }

        // Strict origin check for browser callers: allow chrome-extension://, localhost, 127.0.0.1, or no Origin (native/curl)
        if let origin = req.headers["origin"], !isAllowedOrigin(origin) {
            return jsonError(status: 403, message: "forbidden origin", origin: nil)
        }

        // Optional bearer token enforcement (minimal health is open to loopback/extension for discovery)
        if !authToken.isEmpty && req.path != "/v1/health" {
            let auth = req.headers["authorization"] ?? ""
            let xToken = req.headers["x-comm-harness-token"] ?? ""
            let expectedBearer = "Bearer \(authToken)"
            let ok = Self.constantTimeEquals(auth, expectedBearer) || Self.constantTimeEquals(xToken, authToken)
            if !ok {
                return jsonError(status: 401, message: "unauthorized", origin: req.headers["origin"])
            }
        }

        let origin = req.headers["origin"]

        do {
            switch (req.method, req.path) {
            case ("GET", "/v1/health"):
                // Minimal non-sensitive discovery payload (never expose vaultPath, counts, or model config unauthenticated)
                struct MinimalHealth: Codable {
                    let ok: Bool
                    let stealthMode: Bool
                    let stealthModeChangedAt: Date?
                    let panicMode: Bool
                    let bridgePort: UInt16
                }
                let state = await engine.runtimeState()
                let minimal = MinimalHealth(
                    ok: true,
                    stealthMode: state.stealthMode,
                    stealthModeChangedAt: state.stealthModeChangedAt,
                    panicMode: state.panicMode,
                    bridgePort: state.bridgePort
                )
                return try jsonResponse(status: 200, payload: minimal, origin: origin)

            case ("GET", "/v1/state"):
                let state = await engine.runtimeState()
                return try jsonResponse(status: 200, payload: state, origin: origin)

            case ("POST", "/v1/evaluate"):
                let payload = try decoder.decode(EvaluateRequest.self, from: req.body)
                let decision = await engine.evaluate(payload)
                return try jsonResponse(status: 200, payload: decision, origin: origin)

            case ("POST", "/v1/rewrite"):
                struct RewritePayload: Codable {
                    let request: EvaluateRequest
                    let mode: String?
                }
                let payload = try decoder.decode(RewritePayload.self, from: req.body)
                let res = await engine.rewrite(payload.request, mode: payload.mode ?? "minimal_edit")
                return try jsonResponse(status: 200, payload: res, origin: origin)

            case ("POST", "/v1/decide"):
                struct DecidePayload: Codable {
                    let conversation: ConversationRef?
                    let situation: String
                    let draft: String?
                }
                let payload = try decoder.decode(DecidePayload.self, from: req.body)
                let advice = await engine.adviseDecision(
                    conversation: payload.conversation,
                    situation: payload.situation,
                    draft: payload.draft ?? ""
                )
                return try jsonResponse(status: 200, payload: advice, origin: origin)

            case ("POST", "/v1/sent"):
                struct SentPayload: Codable {
                    let conversation: ConversationRef
                    let outcomeKind: String?
                }
                let payload = try decoder.decode(SentPayload.self, from: req.body)
                await engine.recordMessageSent(conversation: payload.conversation, outcomeKind: payload.outcomeKind ?? "clean_send")
                return try jsonResponse(status: 200, payload: ["ok": true], origin: origin)

            case ("POST", "/v1/label"):
                struct LabelPayload: Codable {
                    let conversation: ConversationRef
                    let digit: Int
                    let applyToContainer: Bool?
                    let ifThenRule: String?
                }
                let payload = try decoder.decode(LabelPayload.self, from: req.body)
                let profile = try await engine.labelConversation(
                    conversation: payload.conversation,
                    digit: payload.digit,
                    applyToContainer: payload.applyToContainer ?? false,
                    ifThenRule: payload.ifThenRule
                )
                return try jsonResponse(status: 200, payload: profile, origin: origin)

            case ("POST", "/v1/mode"):
                struct ModePayload: Codable {
                    let stealthMode: Bool?
                    let panicMode: Bool?
                    let pauseEntityKey: String?
                    let pauseMinutes: Int?
                    let releaseBurstEntityKey: String?
                }
                let payload = try decoder.decode(ModePayload.self, from: req.body)
                if let stealth = payload.stealthMode { await engine.setStealthMode(stealth) }
                if let panic = payload.panicMode { await engine.setPanicMode(panic) }
                if let pKey = payload.pauseEntityKey { await engine.pauseConversation(entityKey: pKey, minutes: payload.pauseMinutes ?? 60) }
                if let bKey = payload.releaseBurstEntityKey { await engine.releaseBurst(entityKey: bKey) }
                let state = await engine.runtimeState()
                return try jsonResponse(status: 200, payload: state, origin: origin)

            case ("GET", "/v1/memories"):
                let mems = await engine.listMemories()
                return try jsonResponse(status: 200, payload: mems, origin: origin)

            case ("POST", "/v1/memories"):
                struct NewMemoryPayload: Codable {
                    let kind: MemoryKind?
                    let title: String
                    let content: String
                    let tags: [String]?
                    let entityKey: String?
                    let domain: Domain?
                    let importance: Int?
                }
                let p = try decoder.decode(NewMemoryPayload.self, from: req.body)
                let item = MemoryItem(
                    kind: p.kind ?? .context,
                    title: p.title,
                    content: p.content,
                    tags: p.tags ?? [],
                    entityKey: p.entityKey,
                    domain: p.domain,
                    importance: p.importance ?? 3
                )
                let saved = try await engine.addMemory(item)
                return try jsonResponse(status: 201, payload: saved, origin: origin)

            case ("GET", "/v1/rag/search"):
                let q = req.query["q"] ?? ""
                let entity = req.query["entityKey"]
                let domain = req.query["domain"].flatMap { Domain(rawValue: $0) }
                let results = await engine.searchSecondBrain(query: q, entityKey: entity, domain: domain)
                return try jsonResponse(status: 200, payload: results, origin: origin)

            case ("GET", "/v1/decisions"):
                let list = await engine.listDecisions()
                return try jsonResponse(status: 200, payload: list, origin: origin)

            case ("GET", "/v1/loops"):
                let list = await engine.listOpenLoops()
                return try jsonResponse(status: 200, payload: list, origin: origin)

            case ("POST", "/v1/loops"):
                let item = try decoder.decode(OpenLoopItem.self, from: req.body)
                let saved = try await engine.saveOpenLoop(item)
                return try jsonResponse(status: 201, payload: saved, origin: origin)

            case ("POST", "/v1/decisions"):
                struct NewDecisionPayload: Codable {
                    let id: String?
                    let title: String
                    let situation: String
                    let entityKey: String?
                    let domain: Domain?
                    let choice: DecisionActionChoice?
                    let status: DecisionStatus?
                    let reasoning: String?
                    let waitMinutes: Int?
                    let outcome: String?
                    let tags: [String]?
                }
                let p = try decoder.decode(NewDecisionPayload.self, from: req.body)
                let waitDate = p.waitMinutes.map { Date().addingTimeInterval(TimeInterval($0 * 60)) }
                let rec = DecisionRecord(
                    id: p.id ?? UUID().uuidString.lowercased(),
                    title: p.title,
                    situation: p.situation,
                    entityKey: p.entityKey,
                    domain: p.domain,
                    choice: p.choice ?? .wait,
                    status: p.status ?? (p.choice == .actNow ? .acted : .waiting),
                    reasoning: p.reasoning ?? "",
                    waitUntil: waitDate,
                    outcome: p.outcome,
                    tags: p.tags ?? []
                )
                let saved = try await engine.saveDecision(rec)
                return try jsonResponse(status: 201, payload: saved, origin: origin)

            case ("GET", "/v1/vault/export"):
                let bundle = await engine.exportPortableVault()
                return try jsonResponse(status: 200, payload: bundle, origin: origin)

            case ("POST", "/v1/vault/import"):
                let bundle = try decoder.decode(PortableVaultBundle.self, from: req.body)
                let summary = try await engine.importPortableVault(bundle)
                return try jsonResponse(status: 200, payload: summary, origin: origin)

            case ("POST", "/v1/brain/extract"):
                struct ExtractPayload: Codable {
                    let conversation: ConversationRef
                    let window: [WindowMessage]
                }
                let p = try decoder.decode(ExtractPayload.self, from: req.body)
                let updates = await engine.extractSecondBrainUpdates(conversation: p.conversation, window: p.window)
                return try jsonResponse(status: 200, payload: updates, origin: origin)

            case ("POST", "/v1/brain/apply"):
                let updates = try decoder.decode(ExtractedSecondBrainUpdates.self, from: req.body)
                let summary = try await engine.applyExtractedUpdates(updates)
                return try jsonResponse(status: 200, payload: summary, origin: origin)

            case ("POST", "/v1/sync/push"):
                struct SyncOpt: Codable { let syncServerURL: String? }
                let opt = try? decoder.decode(SyncOpt.self, from: req.body)
                let res = try await engine.syncPush(serverURLOverride: opt?.syncServerURL)
                return try jsonResponse(status: 200, payload: res, origin: origin)

            case ("POST", "/v1/sync/pull"):
                struct SyncOpt: Codable { let syncServerURL: String? }
                let opt = try? decoder.decode(SyncOpt.self, from: req.body)
                let res = try await engine.syncPull(serverURLOverride: opt?.syncServerURL)
                return try jsonResponse(status: 200, payload: res, origin: origin)

            case ("GET", "/v1/pairing"):
                let payload = await engine.pairingPayload()
                return try jsonResponse(status: 200, payload: payload, origin: origin)

            case ("GET", "/v1/telemetry/summary"):
                let summary = await engine.telemetrySummary()
                return try jsonResponse(status: 200, payload: summary, origin: origin)

            case ("GET", "/v1/profiles"):
                let list = await engine.listProfiles()
                return try jsonResponse(status: 200, payload: list, origin: origin)

            case ("POST", "/v1/profiles"):
                let prof = try decoder.decode(AudienceProfile.self, from: req.body)
                try await engine.upsertAudienceProfile(prof)
                return try jsonResponse(status: 201, payload: prof, origin: origin)

            case ("GET", "/v1/voice"):
                let md = await engine.loadVoiceMarkdown()
                return try jsonResponse(status: 200, payload: ["markdown": md], origin: origin)

            case ("POST", "/v1/voice"):
                struct VoicePayload: Codable { let markdown: String }
                let p = try decoder.decode(VoicePayload.self, from: req.body)
                try await engine.saveVoiceMarkdown(p.markdown)
                return try jsonResponse(status: 200, payload: ["ok": true], origin: origin)

            case ("GET", "/v1/drills"):
                return try jsonResponse(status: 200, payload: CoachDrill.allDrills, origin: origin)

            case ("POST", "/v1/coach/drill"):
                struct DrillPayload: Codable {
                    let drillId: String
                    let userResponse: String
                }
                let p = try decoder.decode(DrillPayload.self, from: req.body)
                let drill = CoachDrill.allDrills.first(where: { $0.id == p.drillId }) ?? CoachDrill.allDrills[0]
                let fb = await engine.runCoachDrill(drill: drill, userResponse: p.userResponse)
                return try jsonResponse(status: 200, payload: fb, origin: origin)

            case ("POST", "/v1/simulate/reply"):
                struct SimPayload: Codable {
                    let personaName: String
                    let personaRole: String
                    let personaInstructions: String
                    let language: String
                    let history: [WindowMessage]
                    let userAction: String?
                }
                let p = try decoder.decode(SimPayload.self, from: req.body)
                let res = await engine.simulateCounterpartyReply(
                    personaName: p.personaName,
                    personaRole: p.personaRole,
                    personaInstructions: p.personaInstructions,
                    language: p.language,
                    history: p.history,
                    userAction: p.userAction ?? "sent"
                )
                return try jsonResponse(status: 200, payload: res, origin: origin)

            case ("POST", "/v1/room/brief"):
                struct BriefPayload: Codable {
                    let conversation: ConversationRef
                    let window: [WindowMessage]
                    let localTimeISO: String?
                }
                let p = try decoder.decode(BriefPayload.self, from: req.body)
                let brief = await engine.briefRoomBeforeDraft(
                    conversation: p.conversation,
                    window: p.window,
                    localTimeISO: p.localTimeISO
                )
                return try jsonResponse(status: 200, payload: brief, origin: origin)

            case ("POST", "/v1/screen/read"):
                guard let handler = onReadScreenRequest else {
                    return jsonError(status: 501, message: "Screen reader unavailable in headless mode", origin: origin)
                }
                let layout = try await handler()
                return try jsonResponse(status: 200, payload: layout, origin: origin)

            case ("GET", "/v1/live/active"):
                if let handler = onLiveStatusRequest, let status = await handler() {
                    return try jsonResponse(status: 200, payload: status, origin: origin)
                }
                return try jsonResponse(status: 200, payload: LiveActiveStatus(active: false, appName: "", roomTitle: "", decision: nil), origin: origin)

            case ("POST", "/v1/live/rewrite"):
                struct LiveRewritePayload: Codable { let mode: String? }
                let p = try decoder.decode(LiveRewritePayload.self, from: req.body)
                guard let handler = onLiveRewriteRequest, let rw = await handler(p.mode ?? "minimal_edit") else {
                    return jsonError(status: 404, message: "No active chat draft in Slack/Discord", origin: origin)
                }
                return try jsonResponse(status: 200, payload: rw, origin: origin)

            case ("POST", "/v1/live/apply"):
                struct LiveApplyPayload: Codable { let text: String }
                let p = try decoder.decode(LiveApplyPayload.self, from: req.body)
                if Tier0Engine.isDirectInsult(p.text) {
                    return jsonError(status: 422, message: "Refusing to apply direct insult text", origin: origin)
                }
                guard let handler = onLiveApplyTextRequest else {
                    return jsonError(status: 501, message: "Live apply unavailable", origin: origin)
                }
                let applied = await handler(p.text)
                return try jsonResponse(status: 200, payload: ["ok": applied], origin: origin)

            default:
                return jsonError(status: 404, message: "not found", origin: origin)
            }
        } catch {
            return jsonError(status: 400, message: error.localizedDescription, origin: origin)
        }
    }

    private static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count { diff |= a[i] ^ b[i] }
        return diff == 0
    }

    private func isAllowedOrigin(_ origin: String) -> Bool {
        // Never allow Origin: null (sandboxed iframes from arbitrary websites) or raw web app origins.
        if origin.hasPrefix("chrome-extension://") {
            guard let url = URL(string: origin),
                  let host = url.host, !host.isEmpty else { return false }
            return true
        }
        guard let url = URL(string: origin),
              url.scheme == "http",
              let host = url.host?.lowercased(),
              host == "127.0.0.1" || host == "localhost" else {
            return false
        }
        return true
    }

    private func jsonResponse<T: Encodable>(status: Int, payload: T, origin: String?) throws -> Data {
        let body = try encoder.encode(payload)
        return httpResponse(status: status, body: body, origin: origin)
    }

    private func jsonError(status: Int, message: String, origin: String?) -> Data {
        let body = (try? encoder.encode(["error": message])) ?? Data("{\"error\":\"error\"}".utf8)
        return httpResponse(status: status, body: body, origin: origin)
    }

    private func httpResponse(status: Int, body: Data, origin: String?) -> Data {
        let statusText: String
        switch status {
        case 200: statusText = "OK"
        case 201: statusText = "Created"
        case 204: statusText = "No Content"
        case 400: statusText = "Bad Request"
        case 401: statusText = "Unauthorized"
        case 403: statusText = "Forbidden"
        case 404: statusText = "Not Found"
        default: statusText = "Error"
        }
        var headers = [
            "HTTP/1.1 \(status) \(statusText)",
            "Content-Type: application/json; charset=utf-8",
            "Content-Length: \(body.count)",
            "Connection: close",
            "Access-Control-Allow-Methods: GET, POST, OPTIONS",
            "Access-Control-Allow-Headers: Content-Type, Authorization, X-Comm-Harness-Token"
        ]
        if let origin, isAllowedOrigin(origin) {
            headers.append("Access-Control-Allow-Origin: \(origin)")
        }
        var data = Data((headers.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        data.append(body)
        return data
    }
}
