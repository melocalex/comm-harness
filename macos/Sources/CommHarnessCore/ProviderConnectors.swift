import Foundation

// MARK: - M2: Read-Only Authorized Slack & Gmail Connectors (Mockable Transport for Offline Verification)

public struct HTTPTransportResponse: Sendable {
    public var statusCode: Int
    public var headers: [String: String]
    public var data: Data

    public init(statusCode: Int, headers: [String: String] = [:], data: Data) {
        self.statusCode = statusCode
        self.headers = headers
        self.data = data
    }
}

public protocol ReadOnlyHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPTransportResponse
}

public struct URLSessionReadOnlyTransport: ReadOnlyHTTPTransport {
    public init() {}
    public func send(_ request: URLRequest) async throws -> HTTPTransportResponse {
        let (data, resp) = try await URLSession.shared.data(for: request)
        guard let http = resp as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        var hdrs: [String: String] = [:]
        for (k, v) in http.allHeaderFields {
            hdrs[String(describing: k).lowercased()] = String(describing: v)
        }
        return HTTPTransportResponse(statusCode: http.statusCode, headers: hdrs, data: data)
    }
}

public struct SlackConnectorResult: Sendable, Equatable {
    public var verification: SlackChannelVerification
    public var recentMessages: [NormalizedHistoryMessage]
    public var rateLimitRetryAfterSeconds: Int?
    public var accessLost: Bool
    public var capabilityState: RouteCapabilityState
}

/// Strictly read-only Slack Web API connector (`conversations.info`, paginated `conversations.members`,
/// `users.info`, `conversations.history`). Respects Retry-After, cursors, and partial access without crashing.
public struct ReadOnlySlackConnector: Sendable {
    private let token: String
    private let transport: any ReadOnlyHTTPTransport

    public init(token: String, transport: any ReadOnlyHTTPTransport = URLSessionReadOnlyTransport()) {
        self.token = token
        self.transport = transport
    }

    public func inspectChannel(
        channelId: String,
        identity: ConfirmedSelfIdentity,
        maxMemberPages: Int = 5,
        sensitiveUserIds: Set<String> = []
    ) async -> SlackConnectorResult {
        var partialReasons: [String] = []
        var isExtShared = false
        var channelName = channelId
        var members: [SlackMemberInfo] = []
        var paginationComplete = true
        var retryAfter: Int? = nil
        var accessLost = false

        // 1. conversations.info
        if let infoResp = await slackGet(endpoint: "conversations.info", query: ["channel": channelId]) {
            if infoResp.status == 429 {
                retryAfter = infoResp.retryAfter
                partialReasons.append("rate_limited_info")
            } else if infoResp.error == "missing_scope" || infoResp.error == "invalid_auth" || infoResp.error == "token_revoked" {
                accessLost = true
                partialReasons.append(infoResp.error ?? "auth_lost")
            } else if let ch = infoResp.json?["channel"] as? [String: Any] {
                channelName = (ch["name"] as? String) ?? channelId
                isExtShared = (ch["is_ext_shared"] as? Bool) ?? false
            } else {
                partialReasons.append(infoResp.error ?? "channel_info_unavailable")
            }
        } else {
            partialReasons.append("network_unavailable")
        }

        // 2. Paginated conversations.members
        var cursor: String? = nil
        var pagesFetched = 0
        var memberIds: [String] = []

        if !accessLost {
            repeat {
                var q = ["channel": channelId, "limit": "200"]
                if let cursor, !cursor.isEmpty { q["cursor"] = cursor }
                guard let memResp = await slackGet(endpoint: "conversations.members", query: q) else {
                    paginationComplete = false
                    partialReasons.append("members_network_error")
                    break
                }
                if memResp.status == 429 {
                    retryAfter = memResp.retryAfter
                    paginationComplete = false
                    partialReasons.append("rate_limited_members")
                    break
                }
                if memResp.error == "missing_scope" || memResp.error == "not_in_channel" || memResp.error == "invalid_auth" {
                    paginationComplete = false
                    partialReasons.append(memResp.error ?? "members_access_denied")
                    if memResp.error == "invalid_auth" { accessLost = true }
                    break
                }
                if let ids = memResp.json?["members"] as? [String] {
                    memberIds.append(contentsOf: ids)
                }
                let meta = memResp.json?["response_metadata"] as? [String: Any]
                let nextCursor = (meta?["next_cursor"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                pagesFetched += 1
                if let nextCursor, !nextCursor.isEmpty {
                    cursor = nextCursor
                    if pagesFetched >= maxMemberPages {
                        paginationComplete = false
                        partialReasons.append("pagination_truncated")
                        break
                    }
                } else {
                    cursor = nil
                }
            } while cursor != nil
        } else {
            paginationComplete = false
        }

        // 3. users.info for observed member IDs
        var userNames: [String: String] = [:]
        for uid in memberIds where !accessLost {
            if let uResp = await slackGet(endpoint: "users.info", query: ["user": uid]),
               let u = uResp.json?["user"] as? [String: Any] {
                let profile = u["profile"] as? [String: Any]
                let name = (profile?["display_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (u["real_name"] as? String)
                    ?? (u["name"] as? String)
                    ?? uid
                userNames[uid] = name
                members.append(SlackMemberInfo(
                    id: uid,
                    displayName: name,
                    email: profile?["email"] as? String,
                    isRestricted: (u["is_restricted"] as? Bool) ?? false,
                    isUltraRestricted: (u["is_ultra_restricted"] as? Bool) ?? false,
                    isBot: (u["is_bot"] as? Bool) ?? false
                ))
            } else {
                partialReasons.append("user_info_partial:\(uid)")
            }
        }

        let verification = AudienceVerifier.verifySlackChannel(
            channelId: channelId,
            channelName: channelName,
            isExtShared: isExtShared,
            members: members,
            paginationComplete: paginationComplete,
            partialAccessReasons: partialReasons,
            confirmedInternalDomains: identity.internalDomains,
            sensitiveUserIds: sensitiveUserIds
        )

        // 4. Bounded conversations.history (read-only)
        var recentMessages: [NormalizedHistoryMessage] = []
        if !accessLost,
           let histResp = await slackGet(endpoint: "conversations.history", query: ["channel": channelId, "limit": "20"]),
           let rawMsgs = histResp.json?["messages"] as? [[String: Any]],
           let rawData = try? JSONSerialization.data(withJSONObject: rawMsgs) {
            let vis: ConversationVisibility = (verification.audienceClass == .confirmedExternal || verification.audienceClass == .sharedChannel)
                ? .externalGroup : .internalGroup
            if let preview = try? HistoryImportAdapters.parseSlackExportJSON(
                data: rawData,
                channelId: channelId,
                channelName: channelName,
                visibility: vis,
                userMap: userNames,
                identity: identity,
                provenance: "slack-api:conversations.history"
            ) {
                recentMessages = preview.messages
            }
        }

        let capState: RouteCapabilityState = accessLost ? .unavailable : (partialReasons.isEmpty ? .activelyProtected : .advisory)

        return SlackConnectorResult(
            verification: verification,
            recentMessages: recentMessages,
            rateLimitRetryAfterSeconds: retryAfter,
            accessLost: accessLost,
            capabilityState: capState
        )
    }

    private struct ParsedSlackResp {
        let status: Int
        let json: [String: Any]?
        let error: String?
        let retryAfter: Int?
    }

    private func slackGet(endpoint: String, query: [String: String]) async -> ParsedSlackResp? {
        var comps = URLComponents(string: "https://slack.com/api/\(endpoint)")
        comps?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let resp = try? await transport.send(req) else { return nil }
        let retryAfter = resp.headers["retry-after"].flatMap(Int.init)
        let obj = (try? JSONSerialization.jsonObject(with: resp.data)) as? [String: Any]
        let ok = (obj?["ok"] as? Bool) ?? false
        let err = ok ? nil : (obj?["error"] as? String)
        return ParsedSlackResp(status: resp.statusCode, json: obj, error: err, retryAfter: retryAfter)
    }
}

public struct GmailReadOnlyProfile: Codable, Sendable, Equatable {
    public var emailAddress: String
    public var messagesTotal: Int
    public var oauthScopeDisclosure: String
    public var accessLost: Bool
    public var recentSentSubjects: [String]
}

/// Strictly read-only Gmail REST API connector (`users/me/profile` + bounded sent search).
/// Explicitly discloses that a search query filter does not restrict OAuth scope permission.
public struct ReadOnlyGmailConnector: Sendable {
    private let accessToken: String
    private let transport: any ReadOnlyHTTPTransport

    public init(accessToken: String, transport: any ReadOnlyHTTPTransport = URLSessionReadOnlyTransport()) {
        self.accessToken = accessToken
        self.transport = transport
    }

    public func fetchProfileAndBoundedSent(maxResults: Int = 10) async -> GmailReadOnlyProfile {
        let disclosure = "Read-only gmail.readonly OAuth scope covers the mailbox; CGuard applies a bounded sent query locally but query filters do not restrict OAuth scope."
        guard let profUrl = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me/profile") else {
            return GmailReadOnlyProfile(emailAddress: "", messagesTotal: 0, oauthScopeDisclosure: disclosure, accessLost: true, recentSentSubjects: [])
        }
        var req = URLRequest(url: profUrl)
        req.httpMethod = "GET"
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        guard let resp = try? await transport.send(req), resp.statusCode == 200,
              let obj = (try? JSONSerialization.jsonObject(with: resp.data)) as? [String: Any],
              let email = obj["emailAddress"] as? String else {
            return GmailReadOnlyProfile(emailAddress: "", messagesTotal: 0, oauthScopeDisclosure: disclosure, accessLost: true, recentSentSubjects: [])
        }
        let total = (obj["messagesTotal"] as? Int) ?? 0
        var subjects: [String] = []
        if let listUrl = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages?q=in:sent&maxResults=\(max(1, min(maxResults, 25)))") {
            var lReq = URLRequest(url: listUrl)
            lReq.httpMethod = "GET"
            lReq.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            if let lResp = try? await transport.send(lReq), lResp.statusCode == 200,
               let lObj = (try? JSONSerialization.jsonObject(with: lResp.data)) as? [String: Any],
               let msgs = lObj["messages"] as? [[String: Any]] {
                subjects = msgs.compactMap { $0["id"] as? String }
            }
        }
        return GmailReadOnlyProfile(
            emailAddress: email,
            messagesTotal: total,
            oauthScopeDisclosure: disclosure,
            accessLost: false,
            recentSentSubjects: subjects
        )
    }
}
