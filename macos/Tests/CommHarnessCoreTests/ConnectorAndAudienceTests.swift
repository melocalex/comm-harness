import XCTest
@testable import CommHarnessCore

final class ConnectorAndAudienceTests: XCTestCase {
    private struct MockTransport: ReadOnlyHTTPTransport {
        let handler: @Sendable (URLRequest) -> HTTPTransportResponse
        func send(_ request: URLRequest) async throws -> HTTPTransportResponse {
            handler(request)
        }
    }

    func testM2SlackSilentExternalGuestAndIncompletePaginationAndRateLimitAndAuthLoss() async {
        let identity = ConfirmedSelfIdentity(
            source: .slackApi,
            accountId: "T_ACME",
            scope: .work,
            selfUserIds: ["U_ALEX"],
            internalDomains: ["acme.dev"]
        )

        // 1. 15-person group with 1 silent restricted guest -> confirmedExternal
        let guestTransport = MockTransport { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("conversations.info") {
                return HTTPTransportResponse(statusCode: 200, data: Data(#"{"ok":true,"channel":{"id":"C_PROJ","name":"project-launch","is_ext_shared":false}}"#.utf8))
            }
            if url.contains("conversations.members") {
                return HTTPTransportResponse(statusCode: 200, data: Data(#"{"ok":true,"members":["U_ALEX","U_DEV1","U_GUEST"],"response_metadata":{"next_cursor":""}}"#.utf8))
            }
            if url.contains("users.info") {
                if url.contains("U_GUEST") {
                    return HTTPTransportResponse(statusCode: 200, data: Data(#"{"ok":true,"user":{"id":"U_GUEST","name":"partner","is_restricted":true,"is_ultra_restricted":false,"is_bot":false,"profile":{"email":"guest@partner.io"}}}"#.utf8))
                }
                return HTTPTransportResponse(statusCode: 200, data: Data(#"{"ok":true,"user":{"id":"U_DEV1","name":"dev1","is_restricted":false,"is_ultra_restricted":false,"is_bot":false,"profile":{"email":"dev@acme.dev"}}}"#.utf8))
            }
            if url.contains("conversations.history") {
                return HTTPTransportResponse(statusCode: 200, data: Data(#"{"ok":true,"messages":[{"type":"message","user":"U_DEV1","text":"Can we ship today?","ts":"1710050000.000100"}]}"#.utf8))
            }
            return HTTPTransportResponse(statusCode: 404, data: Data())
        }

        let connector = ReadOnlySlackConnector(token: "xoxp-synth", transport: guestTransport)
        let res = await connector.inspectChannel(channelId: "C_PROJ", identity: identity)
        XCTAssertEqual(res.verification.audienceClass, .confirmedExternal)
        XCTAssertTrue(res.verification.hasRestrictedGuest)
        XCTAssertTrue(res.verification.paginationComplete)
        XCTAssertEqual(res.capabilityState, .activelyProtected)
        XCTAssertEqual(res.recentMessages.count, 1)

        // 2. Incomplete pagination (next_cursor never empties within maxMemberPages) -> unknownMembership + Advisory
        let truncatedTransport = MockTransport { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("conversations.info") {
                return HTTPTransportResponse(statusCode: 200, data: Data(#"{"ok":true,"channel":{"id":"C_BIG","name":"general","is_ext_shared":false}}"#.utf8))
            }
            if url.contains("conversations.members") {
                return HTTPTransportResponse(statusCode: 200, data: Data(#"{"ok":true,"members":["U_ALEX"],"response_metadata":{"next_cursor":"cursor_page_2"}}"#.utf8))
            }
            if url.contains("users.info") {
                return HTTPTransportResponse(statusCode: 200, data: Data(#"{"ok":true,"user":{"id":"U_ALEX","name":"alex","is_restricted":false,"is_ultra_restricted":false,"is_bot":false,"profile":{"email":"alex@acme.dev"}}}"#.utf8))
            }
            return HTTPTransportResponse(statusCode: 200, data: Data(#"{"ok":true,"messages":[]}"#.utf8))
        }
        let truncRes = await ReadOnlySlackConnector(token: "xoxp-synth", transport: truncatedTransport)
            .inspectChannel(channelId: "C_BIG", identity: identity, maxMemberPages: 1)
        XCTAssertEqual(truncRes.verification.audienceClass, .unknownMembership)
        XCTAssertFalse(truncRes.verification.paginationComplete)
        XCTAssertEqual(truncRes.capabilityState, .advisory)

        // 3. Rate limit HTTP 429 Retry-After respected cleanly
        let rateLimitTransport = MockTransport { _ in
            HTTPTransportResponse(statusCode: 429, headers: ["retry-after": "30"], data: Data(#"{"ok":false,"error":"ratelimited"}"#.utf8))
        }
        let rlRes = await ReadOnlySlackConnector(token: "xoxp-synth", transport: rateLimitTransport)
            .inspectChannel(channelId: "C_RL", identity: identity)
        XCTAssertEqual(rlRes.rateLimitRetryAfterSeconds, 30)
        XCTAssertEqual(rlRes.verification.audienceClass, .unknownMembership)

        // 4. Token revocation / permission loss -> Unavailable
        let revokedTransport = MockTransport { _ in
            HTTPTransportResponse(statusCode: 200, data: Data(#"{"ok":false,"error":"token_revoked"}"#.utf8))
        }
        let revRes = await ReadOnlySlackConnector(token: "xoxp-revoked", transport: revokedTransport)
            .inspectChannel(channelId: "C_REV", identity: identity)
        XCTAssertTrue(revRes.accessLost)
        XCTAssertEqual(revRes.capabilityState, .unavailable)
    }

    func testM2GmailReadOnlyConnectorAndReplyAllExternalVerification() async {
        let gmailTransport = MockTransport { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("/profile") {
                return HTTPTransportResponse(statusCode: 200, data: Data(#"{"emailAddress":"alex@acme.dev","messagesTotal":420}"#.utf8))
            }
            if url.contains("/messages") {
                return HTTPTransportResponse(statusCode: 200, data: Data(#"{"messages":[{"id":"m1"},{"id":"m2"}]}"#.utf8))
            }
            return HTTPTransportResponse(statusCode: 404, data: Data())
        }

        let gmail = ReadOnlyGmailConnector(accessToken: "ya29-synth", transport: gmailTransport)
        let profile = await gmail.fetchProfileAndBoundedSent(maxResults: 5)
        XCTAssertFalse(profile.accessLost)
        XCTAssertEqual(profile.emailAddress, "alex@acme.dev")
        XCTAssertEqual(profile.recentSentSubjects, ["m1", "m2"])
        XCTAssertTrue(profile.oauthScopeDisclosure.lowercased().contains("query filters do not restrict oauth scope"))

        let ver = AudienceVerifier.verifyGmailRecipients(
            to: ["david@partnercorp.com", "eng@acme.dev"],
            cc: ["vp@partnercorp.com", "pm@acme.dev"],
            bcc: ["legal@acme.dev"],
            isReplyAll: true,
            confirmedInternalDomains: ["acme.dev"]
        )
        XCTAssertEqual(ver.audienceClass, .confirmedExternal)
        XCTAssertEqual(ver.externalRecipients.count, 2)
        XCTAssertEqual(ver.uniqueRecipients.count, 5)
        XCTAssertEqual(ver.summaryBadge, "Reply all · 5 recipients · 2 external")
        XCTAssertTrue(ver.hasBcc)
    }
}
