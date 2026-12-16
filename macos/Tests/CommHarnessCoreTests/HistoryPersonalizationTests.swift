import XCTest
@testable import CommHarnessCore

final class HistoryPersonalizationTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cguard-m1-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testM1FourFormatsRepeatImportDeduplicationAndEncryptionAtRest() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try LocalHistoryStore(storeDirectory: dir)

        // 1. Slack Export JSON (with edit, thread, and bot exclusion)
        let slackIdentity = ConfirmedSelfIdentity(
            source: .slackExport,
            accountId: "slack-work-T1",
            scope: .work,
            selfUserIds: ["U_ALEX"],
            internalDomains: ["acme.dev"]
        )
        let slackJSON = """
        [
          {"type":"message","user":"U_ANA","text":"Atualizei o deploy no staging.","ts":"1710000100.000100"},
          {"type":"message","user":"U_ALEX","text":"ok","ts":"1710000120.000100"},
          {"type":"message","user":"U_ANA","text":"Subi o segundo ajuste do pipeline.","ts":"1710000200.000100"},
          {"type":"message","user":"U_ALEX","text":"ok","ts":"1710000230.000100"},
          {"type":"message","user":"U_ANA","text":"Did PR #70 pass?","ts":"1710000300.000100","thread_ts":"1710000300.000100","reply_count":1},
          {"type":"message","user":"U_ALEX","text":"to checando o PR #70 agora, te aviso","ts":"1710000360.000100","thread_ts":"1710000300.000100"}
        ]
        """.data(using: .utf8)!

        let slackPreview = try HistoryImportAdapters.parseSlackExportJSON(
            data: slackJSON,
            channelId: "C_ENG",
            channelName: "#engineering",
            visibility: .internalGroup,
            userMap: ["U_ALEX": "Alex", "U_ANA": "Ana"],
            identity: slackIdentity
        )
        XCTAssertEqual(slackPreview.outgoingCount, 3)
        XCTAssertEqual(slackPreview.incomingCount, 3)

        let c1 = try store.commit(preview: slackPreview)
        XCTAssertEqual(c1.inserted, 6)
        // Repeat import must skip all duplicates!
        let c1Repeat = try store.commit(preview: slackPreview)
        XCTAssertEqual(c1Repeat.inserted, 0)
        XCTAssertEqual(c1Repeat.duplicatesSkipped, 6)

        // Two legitimate identical "ok" replies MUST both be preserved
        let okReplies = store.allMessages(accountId: "slack-work-T1").filter { $0.direction == .outgoing && $0.text == "ok" }
        XCTAssertEqual(okReplies.count, 2)

        // Edited Slack thread message upserts cleanly
        let editedJSON = """
        [
          {"type":"message","user":"U_ALEX","text":"to checando o PR #70 e os logs agora, te aviso","ts":"1710000360.000100","thread_ts":"1710000300.000100","edited":{"ts":"1710000400"}}
        ]
        """.data(using: .utf8)!
        let editPreview = try HistoryImportAdapters.parseSlackExportJSON(
            data: editedJSON,
            channelId: "C_ENG",
            channelName: "#engineering",
            visibility: .internalGroup,
            userMap: ["U_ALEX": "Alex"],
            identity: slackIdentity
        )
        let editCommit = try store.commit(preview: editPreview)
        XCTAssertEqual(editCommit.updated, 1)

        // 2. WhatsApp TXT (PT-BR dates, multiline, system line, media omitted)
        let waIdentity = ConfirmedSelfIdentity(
            source: .whatsappTxt,
            accountId: "wa-personal",
            scope: .personal,
            selfLabels: ["Alex"]
        )
        let waText = """
        15/03/2026, 20:10 - Messages and calls are end-to-end encrypted.
        15/03/2026, 20:11 - Lucas: bora jantar hoje?
        15/03/2026, 20:12 - Alex: bora, to saindo em 15 min
        passo ai na frente
        15/03/2026, 20:13 - Lucas: <Media omitted>
        """
        let waPreview = try HistoryImportAdapters.parseWhatsAppExportTXT(
            text: waText,
            conversationId: "wa-dm-lucas-friend",
            conversationTitle: "Lucas",
            visibility: .privateDM,
            identity: waIdentity
        )
        XCTAssertEqual(waPreview.outgoingCount, 1)
        XCTAssertEqual(waPreview.incomingCount, 1)
        XCTAssertTrue(waPreview.messages.last?.text.contains("passo ai na frente") == true)
        let waC1 = try store.commit(preview: waPreview)
        let waC2 = try store.commit(preview: waPreview)
        XCTAssertEqual(waC1.inserted, 2)
        XCTAssertEqual(waC2.duplicatesSkipped, 2)

        // 3. Telegram JSON (mixed text entities + forwarded message MUST NOT be learned as Alex's voice)
        let tgIdentity = ConfirmedSelfIdentity(
            source: .telegramJson,
            accountId: "tg-personal",
            scope: .personal,
            selfUserIds: ["user100"]
        )
        let tgJSON = """
        {
          "name": "Mateo",
          "type": "personal_chat",
          "id": 99123,
          "messages": [
            {"id": 1, "type": "service", "text": ""},
            {"id": 2, "type": "message", "date_unixtime": "1710001000", "from": "Mateo", "from_id": "user200", "text": "Puedes revisar el enlace?"},
            {"id": 3, "type": "message", "date_unixtime": "1710001050", "from": "Alex", "from_id": "user100", "reply_to_message_id": 2, "text": ["Dale, lo reviso ", {"type": "bold", "text": "hoy"}]},
            {"id": 4, "type": "message", "date_unixtime": "1710001100", "from": "Alex", "from_id": "user100", "forwarded_from": "Someone Else", "text": "Forwarded corporate fluff that is not my voice"}
          ]
        }
        """.data(using: .utf8)!
        let tgPreview = try HistoryImportAdapters.parseTelegramExportJSON(data: tgJSON, identity: tgIdentity)
        let tgC1 = try store.commit(preview: tgPreview)
        let tgC2 = try store.commit(preview: tgPreview)
        XCTAssertEqual(tgC1.inserted, 3)
        XCTAssertEqual(tgC2.duplicatesSkipped, 3)
        let tgPairs = store.retrieveStylePairs(
            accountId: "tg-personal",
            scope: .personal,
            conversationId: "99123",
            visibility: .privateDM,
            queryIncoming: "revisar enlace"
        )
        XCTAssertEqual(tgPairs.count, 1)
        XCTAssertEqual(tgPairs.first?.myResponse, "Dale, lo reviso hoy")
        XCTAssertFalse(tgPairs.contains { $0.myResponse.contains("Forwarded corporate fluff") })

        // 4. Gmail Takeout MBOX (confirmed alias, strips quoted reply + signature, skips newsletter)
        let gmailIdentity = ConfirmedSelfIdentity(
            source: .gmailMbox,
            accountId: "gmail-work",
            scope: .work,
            selfEmails: ["alex@acme.dev", "alex.alias@acme.dev"],
            internalDomains: ["acme.dev"]
        )
        let mbox = """
        From news@vendor.com Mon Mar 16 09:00:00 +0000 2026
        From: Weekly Digest <noreply@vendor.com>
        To: alex@acme.dev
        Subject: Newsletter
        List-Unsubscribe: <mailto:unsub@vendor.com>
        Message-ID: <news-1@vendor.com>

        Ignore this newsletter.

        From alex.alias@acme.dev Mon Mar 16 10:15:00 +0000 2026
        From: Alex <alex.alias@acme.dev>
        To: client@partner.io
        Subject: Re: Q4 Plan
        Message-ID: <msg-2@acme.dev>
        In-Reply-To: <msg-1@partner.io>

        Fair point on timeline visibility. Let's review the checklist at 4 PM.

        On Mon, Mar 16, 2026 Client wrote:
        > Original quoted message that must be stripped
        --
        Alex Melo | Head of AI
        """
        let gmailPreview = try HistoryImportAdapters.parseGmailMbox(text: mbox, identity: gmailIdentity)
        XCTAssertEqual(gmailPreview.parsedMessages, 1)
        XCTAssertEqual(gmailPreview.outgoingCount, 1)
        XCTAssertEqual(gmailPreview.messages.first?.text, "Fair point on timeline visibility. Let's review the checklist at 4 PM.")
        let g1 = try store.commit(preview: gmailPreview)
        let g2 = try store.commit(preview: gmailPreview)
        XCTAssertEqual(g1.inserted, 1)
        XCTAssertEqual(g2.duplicatesSkipped, 1)

        // Verify encrypted storage on disk does NOT contain raw plaintext!
        let encBytes = try Data(contentsOf: dir.appendingPathComponent("history.enc.json"))
        let encStr = String(decoding: encBytes, as: UTF8.self)
        XCTAssertFalse(encStr.contains("Fair point on timeline visibility"))
        XCTAssertFalse(encStr.contains("bora, to saindo"))
    }

    func testM1TwoLucasesSamePersonDMvsClientGroupCancelAndDeletionAfterRestart() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try LocalHistoryStore(storeDirectory: dir)
        let workId = ConfirmedSelfIdentity(source: .slackExport, accountId: "slack-work", scope: .work, selfUserIds: ["U_ALEX"])

        // Same person (Lucas Work) in 1:1 DM vs External Client Group
        let dmJSON = """
        [
          {"type":"message","user":"U_LUCAS_WORK","text":"ta pronto o script?","ts":"1710010000.000100"},
          {"type":"message","user":"U_ALEX","text":"to finalizando aqui, ja subo no branch","ts":"1710010050.000100"}
        ]
        """.data(using: .utf8)!
        let clientGroupJSON = """
        [
          {"type":"message","user":"U_LUCAS_WORK","text":"Can we confirm the rollout status?","ts":"1710020000.000100"},
          {"type":"message","user":"U_ALEX","text":"Rollout is on track. We will share staging validation metrics before sign-off.","ts":"1710020060.000100"}
        ]
        """.data(using: .utf8)!

        _ = try store.commit(preview: try HistoryImportAdapters.parseSlackExportJSON(
            data: dmJSON, channelId: "D_LUCAS", channelName: "Lucas", visibility: .privateDM,
            userMap: ["U_ALEX": "Alex", "U_LUCAS_WORK": "Lucas"], identity: workId
        ))
        _ = try store.commit(preview: try HistoryImportAdapters.parseSlackExportJSON(
            data: clientGroupJSON, channelId: "C_CLIENT_ALPHA", channelName: "#client-alpha", visibility: .externalGroup,
            userMap: ["U_ALEX": "Alex", "U_LUCAS_WORK": "Lucas"], identity: workId
        ))

        // Second person named Lucas on Personal WhatsApp
        let personalId = ConfirmedSelfIdentity(source: .whatsappTxt, accountId: "wa-personal", scope: .personal, selfLabels: ["Alex"])
        let personalLucas = try HistoryImportAdapters.parseWhatsAppExportTXT(
            text: "04/05/2026, 19:00 - Lucas: e ai, futebol quinta?\n04/05/2026, 19:02 - Alex: bora demais",
            conversationId: "wa-lucas-2",
            conversationTitle: "Lucas",
            visibility: .privateDM,
            identity: personalId
        )
        XCTAssertTrue(personalLucas.ambiguousDateFormats)
        _ = try store.commit(preview: personalLucas)

        // Verify contrasting style previews & ZERO cross-account leakage!
        let dmPreview = store.styleProfilePreview(accountId: "slack-work", scope: .work, conversationId: "D_LUCAS", conversationTitle: "Lucas", visibility: .privateDM)
        let clientPreview = store.styleProfilePreview(accountId: "slack-work", scope: .work, conversationId: "C_CLIENT_ALPHA", conversationTitle: "#client-alpha", visibility: .externalGroup)
        XCTAssertTrue(dmPreview.examplePreview.contains("to finalizando"))
        XCTAssertTrue(clientPreview.examplePreview.contains("staging validation"))
        XCTAssertFalse(clientPreview.supportingSnippets.contains { $0.contains("bora demais") })

        // Cross-account query MUST return empty
        let leaked = store.retrieveStylePairs(accountId: "slack-work", scope: .work, conversationId: "wa-lucas-2", visibility: .privateDM, queryIncoming: "futebol")
        XCTAssertTrue(leaked.isEmpty)

        // Cancelled import must NOT persist
        let cancelPreview = try HistoryImportAdapters.parseWhatsAppExportTXT(
            text: "20/03/2026, 10:00 - Alex: should not be saved",
            conversationId: "wa-cancelled",
            conversationTitle: "Cancelled",
            visibility: .privateDM,
            identity: personalId
        )
        let cancelRes = try store.commit(preview: cancelPreview, cancelled: true)
        XCTAssertTrue(cancelRes.cancelled)
        XCTAssertTrue(store.allMessages().filter { $0.conversationId == "wa-cancelled" }.isEmpty)

        // Bot identity as self must be rejected
        let botId = ConfirmedSelfIdentity(source: .slackExport, accountId: "slack-work", scope: .work, selfUserIds: ["B_RAVEN"])
        XCTAssertThrowsError(try HistoryImportAdapters.parseSlackExportJSON(
            data: dmJSON, channelId: "D_RAVEN", channelName: "Raven", visibility: .privateDM, userMap: [:], identity: botId
        ))

        // Unsafe archive path rejected
        XCTAssertThrowsError(try HistoryImportAdapters.validateArchiveEntryPath("../../etc/passwd"))

        // Deletion verified after full store restart!
        let removed = try store.deleteConversation(accountId: "wa-personal", conversationId: "wa-lucas-2")
        XCTAssertEqual(removed, 2)
        let reloaded = try LocalHistoryStore(storeDirectory: dir)
        XCTAssertTrue(reloaded.allMessages(accountId: "wa-personal").isEmpty)
        XCTAssertEqual(reloaded.allMessages(accountId: "slack-work").count, 4)
    }

    func testEndToEndScopedPersonalizationSafetyInvariantsAndReversibleLearning() async throws {
        let histDir = try makeTempDir()
        let cfgDir = try makeTempDir()
        let vaultDir = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: histDir)
            try? FileManager.default.removeItem(at: cfgDir)
            try? FileManager.default.removeItem(at: vaultDir)
        }

        let store = try LocalHistoryStore(storeDirectory: histDir)
        let workId = ConfirmedSelfIdentity(
            source: .slackExport,
            accountId: "slack_export/work/cdxpay",
            scope: .work,
            selfUserIds: ["U_ALEX"]
        )
        let dmJSON = """
        [
          {"type":"message","user":"U_RAVEN","text":"consegue subir o PR #70 hoje?","ts":"1710010000.000100"},
          {"type":"message","user":"U_ALEX","text":"to revisando os testes aqui, ja te mando o link","ts":"1710010050.000100"},
          {"type":"message","user":"U_RAVEN","text":"e o deploy da foundation?","ts":"1710010200.000100"},
          {"type":"message","user":"U_ALEX","text":"vou validar staging primeiro e te aviso","ts":"1710010260.000100"},
          {"type":"message","user":"U_RAVEN","text":"consegue confirmar o prazo?","ts":"1710010400.000100"},
          {"type":"message","user":"U_ALEX","text":"deixa eu checar o escopo e ja retorno","ts":"1710010460.000100"}
        ]
        """.data(using: .utf8)!
        _ = try store.commit(preview: try HistoryImportAdapters.parseSlackExportJSON(
            data: dmJSON,
            channelId: "cdxpay::raven",
            channelName: "Raven",
            visibility: .privateDM,
            userMap: ["U_ALEX": "Alex", "U_RAVEN": "Raven"],
            identity: workId
        ))

        let configStore = ConfigStore(configDirectory: cfgDir)
        var cfg = configStore.loadConfig()
        cfg.stealthMode = false
        cfg.provider = .ollama
        cfg.apiKey = ""
        cfg.localFallbackURL = "" // Force deterministic local fallback path
        cfg.vaultPath = vaultDir.path
        try configStore.saveConfig(cfg)

        let engine = HarnessEngine(configStore: configStore, vault: SecondBrainVault(vaultPath: vaultDir.path), historyStore: store)

        // 1. Live rewrite for Raven DM in cdxpay automatically applies scoped PT-BR lowercase personalization
        let ravenDM = ConversationRef(
            platform: .slack,
            workspace: "cdxpay",
            conversationId: "cdxpay::raven",
            title: "Raven",
            kind: .dm
        )
        let buyTime = await engine.rewrite(
            EvaluateRequest(conversation: ravenDM, draft: "fine I'll ship it all tonight", useLLM: false),
            mode: "buy_time"
        )
        XCTAssertEqual(buyTime.personalizationApplied, true)
        XCTAssertEqual(buyTime.personalizationConfidence, "medium")
        XCTAssertTrue(buyTime.passedInvariants)
        XCTAssertTrue(buyTime.rewritten.first?.isLowercase == true, "Expected lowercase opening from scoped history, got: \(buyTime.rewritten)")

        // 2. Zero cross-visibility leakage: external client group with same workspace MUST NOT inherit Raven DM style
        let externalClient = ConversationRef(
            platform: .slack,
            workspace: "cdxpay",
            conversationId: "cdxpay::#client-alpha",
            title: "#client-alpha",
            kind: .channel
        )
        _ = try await engine.labelConversation(conversation: externalClient, digit: 2) // work_client -> externalGroup
        let clientRewrite = await engine.rewrite(
            EvaluateRequest(conversation: externalClient, draft: "I'll deliver it today", useLLM: false),
            mode: "buy_time"
        )
        XCTAssertEqual(clientRewrite.personalizationApplied, false)

        // 3. Familiarity NEVER weakens direct insult holds or lets fallback return an insult/profanity remnant
        let insultDecision = await engine.evaluate(
            EvaluateRequest(conversation: ravenDM, draft: "fuck uuu bitch", useLLM: false)
        )
        XCTAssertTrue(insultDecision.severity >= .c2)
        XCTAssertTrue(insultDecision.action == .interceptPanel || insultDecision.action == .interceptHardC3)
        let insultRewrite = await engine.rewrite(
            EvaluateRequest(conversation: ravenDM, draft: "fuck uuu bitch", useLLM: false),
            mode: "minimal_edit"
        )
        XCTAssertFalse(insultRewrite.passedInvariants)
        XCTAssertTrue(insultRewrite.rewritten.isEmpty)

        // 4. Inspectable, reversible learning from accepted rewrites (and skipped when Stealth is ON)
        await engine.recordAcceptedRewrite(
            conversation: ravenDM,
            originalDraft: "yooooo raven terrible review are you retarded",
            acceptedText: "raven, can we review the diff on PR #70 together?"
        )
        let learned = store.allMessages().filter { $0.provenance == "accepted_rewrite" }
        XCTAssertEqual(learned.count, 1)
        XCTAssertEqual(learned.first?.text, "raven, can we review the diff on PR #70 together?")

        // Exclude reverses learning immediately
        try store.setRejected(messageId: learned[0].id, rejected: true)
        let afterExclude = store.retrieveStylePairs(
            accountId: learned[0].accountId,
            scope: .work,
            conversationId: ravenDM.conversationId,
            visibility: .privateDM,
            queryIncoming: "PR #70"
        )
        XCTAssertFalse(afterExclude.contains { $0.messageId == learned[0].id })

        // Accepted suggestion containing a secret must NEVER be stored
        await engine.recordAcceptedRewrite(
            conversation: ravenDM,
            originalDraft: "key",
            acceptedText: "here is sk-TESTFAKE1234567890abcdef"
        )
        XCTAssertFalse(store.allMessages().contains { $0.text.contains("sk-TESTFAKE") })

        // Stealth ON: recordAcceptedRewrite MUST NOT persist anything + stealthModeChangedAt updates
        let beforeStealth = await engine.runtimeState().stealthModeChangedAt
        await engine.setStealthMode(true)
        let afterStealth = await engine.runtimeState()
        XCTAssertTrue(afterStealth.stealthMode)
        XCTAssertNotEqual(afterStealth.stealthModeChangedAt, beforeStealth)
        await engine.recordAcceptedRewrite(
            conversation: ravenDM,
            originalDraft: "test",
            acceptedText: "private stealth rewrite should never be stored"
        )
        XCTAssertFalse(store.allMessages().contains { $0.text.contains("private stealth rewrite") })
    }
}
