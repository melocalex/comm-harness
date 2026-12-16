import XCTest
@testable import CommHarnessCore

final class CommHarnessCoreTests: XCTestCase {
    func testSharedDirectInsults() throws {
        let root = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let cases = try JSONDecoder().decode([String: Bool].self, from: Data(contentsOf: root.appendingPathComponent("extension/test/fixtures/direct-insults.json")))
        for (draft, expected) in cases {
            XCTAssertEqual(Tier0Engine.isDirectInsult(draft), expected, draft)
        }
    }

    func testCommitmentBoundaries() {
        for draft in ["beleza faço isso hoje ainda", "I'll deliver today", "lo entrego mañana"] {
            XCTAssertEqual(ContinuityEngine.classifyCommitmentCandidate(text: draft), .commitment)
        }
        for draft in ["não faço isso hoje", "talvez entrego amanhã", "entrego sexta?", "I will not deliver today"] {
            XCTAssertNotEqual(ContinuityEngine.classifyCommitmentCandidate(text: draft), .commitment)
        }
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ch-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testStealthWaitStaysOutOfHistoryAndCountsOnce() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let engine = HarnessEngine(configStore: ConfigStore(configDirectory: dir),
            vault: SecondBrainVault(vaultPath: dir.appendingPathComponent("vault").path))
        await engine.setStealthMode(true)
        try await engine.parkFromGate(entityKey: "room", title: "Example", text: "private sample", minutes: 15)
        let parked = await engine.getParkedDraft(entityKey: "room")
        let records = await engine.listDecisions()
        XCTAssertEqual(parked?.text, "private sample")
        XCTAssertTrue(records.isEmpty)
        await engine.setStealthMode(false)
        try await engine.parkFromGate(entityKey: "second", title: "Demo", text: "public sample", minutes: 15)
        let saved = await engine.listDecisions()
        let totals = await engine.telemetrySummary()
        XCTAssertEqual(saved.map { $0.situation }, ["public sample"])
        XCTAssertEqual(totals.waitsChosen, 2)
    }

    func testSlackDirectInsultsRequireReview() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let engine = HarnessEngine(configStore: ConfigStore(configDirectory: dir),
                                   vault: SecondBrainVault(vaultPath: dir.appendingPathComponent("vault").path))
        let room = ConversationRef(platform: .slack, conversationId: "raven", title: "Raven")
        XCTAssertEqual(Tier0Engine.softenedDraft("you fuck ass bictch"), "")
        XCTAssertEqual(Tier0Engine.softenedDraft("yooo Raven you fucking prick"), "yooo Raven")
        XCTAssertEqual(Tier0Engine.softenedDraft("yooooo raven you prick ass bitch"), "yooooo raven")
        XCTAssertTrue(Tier0Engine.isDirectInsult("yooooo raven terrible review are you retarded"))
        XCTAssertTrue(Tier0Engine.isDirectInsult("fuck uuu bitch"))
        XCTAssertFalse(Tier0Engine.isDirectInsult(Tier0Engine.softenedDraft("yooooo raven terrible review are you retarded") ?? ""))
        for draft in ["you fuck ass bictch", "you fuck ass bitch", "yooo raven you fucking prick", "yooooo raven you prick ass bitch", "are you retarded", "fuck uuu bitch", "Fuck ass prick", "you idiot!", "vai se foder"] {
            let result = await engine.evaluate(EvaluateRequest(conversation: room, draft: draft, useLLM: false))
            XCTAssertEqual(result.action, .interceptPanel)
            XCTAssertEqual(result.cooldownSeconds, 5, "Direct insult must enforce 5s hold")
            XCTAssertTrue(result.reasons.contains { $0.code == .insultPerson })
        }
        let result = await engine.evaluate(EvaluateRequest(conversation: room, draft: "check my fucking pr", useLLM: false))
        XCTAssertFalse(result.reasons.contains { $0.code == .insultPerson })
    }

    func testBurstBufferHoldsOnThirdMessageAndPassesCorrections() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ConfigStore(configDirectory: dir.appendingPathComponent("cfg"))
        let vault = SecondBrainVault(vaultPath: dir.appendingPathComponent("vault").path)
        let engine = HarnessEngine(configStore: store, vault: vault)

        let conv = ConversationRef(platform: .slack, workspace: "acme", conversationId: "c1", title: "#general", kind: .channel)
        _ = try await engine.labelConversation(conversation: conv, digit: 1) // work_internal
        let workDayISO = "2026-12-15T15:00:00Z" // Midday Tuesday (outside quiet hours)

        // 1st and 2nd pass cleanly
        let d1 = await engine.evaluate(EvaluateRequest(conversation: conv, draft: "first message about the deploy", useLLM: false, localTimeISO: workDayISO))
        XCTAssertEqual(d1.action, .pass)
        await engine.recordMessageSent(conversation: conv)

        let d2 = await engine.evaluate(EvaluateRequest(conversation: conv, draft: "second message about logs", useLLM: false, localTimeISO: workDayISO))
        XCTAssertEqual(d2.action, .pass)
        await engine.recordMessageSent(conversation: conv)

        // 3rd triggers burst hold
        let d3 = await engine.evaluate(EvaluateRequest(conversation: conv, draft: "third rapid message right after", useLLM: false, localTimeISO: workDayISO))
        XCTAssertEqual(d3.action, .holdBurstNewline)
        XCTAssertTrue(d3.reasons.contains(where: { $0.code == .burstN }))

        // Short *correction bypasses burst hold
        let corr = await engine.evaluate(EvaluateRequest(conversation: conv, draft: "*deploy", useLLM: false, localTimeISO: workDayISO))
        XCTAssertEqual(corr.action, .pass)
    }

    func testHardBlocklistC3AndOfficeStealthModeCopy() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ConfigStore(configDirectory: dir.appendingPathComponent("cfg"))
        var cfg = AppConfig(stealthMode: true, hardBlocklist: ["badword"], vaultPath: dir.appendingPathComponent("vault").path)
        try store.saveConfig(cfg)
        let engine = HarnessEngine(configStore: store)

        let conv = ConversationRef(platform: .slack, workspace: "acme", conversationId: "c2", title: "#client-x", kind: .channel)
        let res = await engine.evaluate(EvaluateRequest(conversation: conv, draft: "this is complete badword right now", useLLM: false))

        XCTAssertEqual(res.severity, .c3)
        XCTAssertEqual(res.action, .interceptHardC3)
        XCTAssertEqual(res.cooldownSeconds, 10)
        // Office Stealth Mode must NEVER show embarrassing/emotional words
        XCTAssertTrue(res.presentation.stealthMode)
        XCTAssertEqual(res.presentation.dotStyle, "muted_alert")
        XCTAssertFalse(res.presentation.headline.lowercased().contains("slur"))
        XCTAssertFalse(res.presentation.headline.lowercased().contains("anger"))
        XCTAssertEqual(res.presentation.headline, "review phrasing")

        // Toggle off stealth mode -> normal mode shows direct factual phrasing
        cfg.stealthMode = false
        try await engine.updateConfig(cfg)
        let resNormal = await engine.evaluate(EvaluateRequest(conversation: conv, draft: "this is complete badword right now", useLLM: false))
        XCTAssertFalse(resNormal.presentation.stealthMode)
        XCTAssertEqual(resNormal.presentation.dotStyle, "red")
    }

    func testDecisionPressureOffersWaitOption() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ConfigStore(configDirectory: dir.appendingPathComponent("cfg"))
        let vault = SecondBrainVault(vaultPath: dir.appendingPathComponent("vault").path)
        let engine = HarnessEngine(configStore: store, vault: vault)

        let conv = ConversationRef(platform: .telegram, workspace: "tg", conversationId: "u123", title: "Alex Partner", kind: .dm)
        let req = EvaluateRequest(
            conversation: conv,
            draft: "ok I can probably ship it tonight",
            window: [WindowMessage(who: "them", text: "Need an answer now — can you commit before EOD?")],
            useLLM: false
        )
        let decision = await engine.evaluate(req)
        XCTAssertEqual(decision.action, .offerWaitDecision)
        XCTAssertTrue(decision.decisionSupport?.detected == true)
        XCTAssertFalse(decision.decisionSupport?.waitReplyOption.isEmpty ?? true)
    }

    func testAntiRoboticRewriteValidator() {
        let orig = "isso aqui nao faz sentido, precisa corrigir @joao"
        let robotic = "Compreendo sua frustração! Vamos alinhar nossas expectativas para resolver isso. Espero que isso ajude."
        let bad = RewriteValidator.validate(original: orig, rewritten: robotic, mode: "minimal_edit")
        XCTAssertFalse(bad.passed)
        XCTAssertTrue(bad.reasons.contains(where: { $0.hasPrefix("robotic_cliche:") }))
        XCTAssertTrue(bad.reasons.contains("dropped_mention:@joao"))

        let human = "isso aqui ainda não fechou, precisa ajustar @joao"
        let good = RewriteValidator.validate(original: orig, rewritten: human, mode: "minimal_edit")
        XCTAssertTrue(good.passed, "Expected natural human rewrite to pass, got: \(good.reasons)")
    }

    func testPrivacyRedactorFailClosedAndRestore() {
        let text = "Hey Carlos, send it to carlos@acme.com with key sk-1234567890abcdef12345"
        let red = PrivacyRedactor.redact(text, knownNames: ["Carlos"])
        XCTAssertTrue(red.containsSecret)
        XCTAssertFalse(red.redactedText.contains("sk-1234567890abcdef12345"))
        XCTAssertFalse(red.redactedText.contains("carlos@acme.com"))
        XCTAssertFalse(red.redactedText.contains("Carlos"))
        XCTAssertEqual(red.restore(red.redactedText), text)
    }

    func testSecondBrainPortableRAGAndMultiMachineMerge() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let vaultA = SecondBrainVault(vaultPath: dir.appendingPathComponent("machineA").path)
        let vaultB = SecondBrainVault(vaultPath: dir.appendingPathComponent("machineB").path)

        // Machine A stores a memory, a decision, and a user-pinned profile
        let mem = MemoryItem(
            kind: .lesson,
            title: "Never rush pricing on Friday",
            content: "Quando cliente pede orçamento sexta à noite, sempre esperar até segunda antes de responder.",
            tags: ["pricing", "client"],
            entityKey: "slack:acme:client-x",
            domain: .workClient,
            importance: 5
        )
        try vaultA.upsertMemory(mem)

        let dec = DecisionRecord(
            title: "Scope change on Client X",
            situation: "Client asked for extra feature before Monday",
            entityKey: "slack:acme:client-x",
            domain: .workClient,
            choice: .wait,
            status: .waiting,
            reasoning: "Wait 24h to estimate properly"
        )
        try vaultA.upsertDecision(dec)

        let userProfile = AudienceProfile(
            key: "slack:acme:client-x",
            displayName: "Client X",
            domain: .workClient,
            source: .user,
            confidence: 1.0
        )
        try vaultA.upsertProfile(userProfile)

        // Export from Machine A and merge into Machine B (which had an inferred profile for same key)
        let inferredOnB = AudienceProfile(
            key: "slack:acme:client-x",
            displayName: "Client X",
            domain: .workInternal,
            source: .inferred,
            confidence: 0.6,
            updatedAt: Date().addingTimeInterval(600)
        )
        try vaultB.upsertProfile(inferredOnB)

        let bundle = vaultA.exportBundle()
        let summary = try vaultB.importAndMerge(bundle)
        XCTAssertEqual(summary.memoriesAdded, 1)
        XCTAssertEqual(summary.decisionsAdded, 1)

        // Verify accent-insensitive PT-BR RAG search works on Machine B
        let ragB = SecondBrainRAG(vault: vaultB)
        let hits = ragB.search(query: "orcamento sexta cliente", entityKey: "slack:acme:client-x", domain: .workClient)
        XCTAssertFalse(hits.isEmpty)
        XCTAssertEqual(hits.first?.id, mem.id)
        let otherWorkspace = ragB.search(query: "orcamento sexta cliente", entityKey: "slack:other:client-x", domain: .workClient)
        XCTAssertTrue(otherWorkspace.isEmpty)
        XCTAssertTrue(ragB.search(query: "orcamento sexta cliente", entityKey: "slack:acme:client-x", domain: .partner).isEmpty)
        XCTAssertTrue(ragB.search(query: "orcamento sexta cliente", entityKey: "").isEmpty)
    }

    func testStrictestMemberInGroupTightensProfile() {
        let execProfile = AudienceProfile(
            key: "slack:acme:ceo",
            displayName: "Maria CEO",
            domain: .recruitingExec,
            powerDynamic: .externalHighStakes,
            privacyBand: .localOnly,
            source: .user,
            confidence: 1.0
        )
        let groupProfile = AudienceProfile(
            key: "slack:acme:random",
            displayName: "#random",
            domain: .workInternal,
            powerDynamic: .peer,
            privacyBand: .redactedCloud,
            source: .user,
            confidence: 1.0
        )
        let resolver = AudienceResolver(profiles: [execProfile, groupProfile])
        let ref = ConversationRef(
            platform: .slack,
            workspace: "acme",
            conversationId: "random",
            title: "#random",
            kind: .group,
            participantNames: ["Maria CEO", "Dev Peer"]
        )
        let resolved = resolver.resolve(ref)
        XCTAssertEqual(resolved.powerDynamic, .externalHighStakes)
        XCTAssertEqual(resolved.privacyBand, .localOnly)
    }

    func testWorkPersonalLoveOpenLoopsAndSolvedRAG() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let vaultA = SecondBrainVault(vaultPath: dir.appendingPathComponent("mA").path)
        let vaultB = SecondBrainVault(vaultPath: dir.appendingPathComponent("mB").path)

        let workTodo = OpenLoopItem(
            area: .work,
            personOrRoom: "Sarah Chen",
            title: "Send revised Q1 estimate",
            details: "Include infra costs before committing",
            status: .open
        )
        let loveTodo = OpenLoopItem(
            area: .love,
            personOrRoom: "Partner",
            title: "Plan Saturday dinner and talk calmly about schedule",
            details: "Promised to confirm restaurant by Thursday",
            status: .open
        )
        let personalSolved = OpenLoopItem(
            area: .personal,
            personOrRoom: "Lucas",
            title: "Split trip Airbnb cost",
            details: "Sent Pix and confirmed",
            status: .solved,
            resolutionNote: "Paid and settled"
        )

        try vaultA.upsertOpenLoop(workTodo)
        try vaultA.upsertOpenLoop(loveTodo)
        try vaultA.upsertOpenLoop(personalSolved)

        // Portable merge to second machine (e.g. Android / second Mac)
        let summary = try vaultB.importAndMerge(vaultA.exportBundle())
        XCTAssertEqual(summary.openLoopsAdded, 3)

        let ragB = SecondBrainRAG(vault: vaultB)
        let loveHits = ragB.search(query: "Saturday dinner restaurant Partner", domain: .partner)
        XCTAssertEqual(loveHits.first?.id, loveTodo.id)
        XCTAssertEqual(loveHits.first?.sourceType, "todo")

        let solvedHits = ragB.search(query: "Airbnb Lucas split")
        XCTAssertEqual(solvedHits.first?.id, personalSolved.id)
        XCTAssertEqual(solvedHits.first?.sourceType, "solved")
    }

    func testProactiveRoomBriefRecommendsWaitBeforeTyping() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ConfigStore(configDirectory: dir.appendingPathComponent("cfg"))
        let cfg = AppConfig(provider: .ollama, apiKey: "", localFallbackURL: "", vaultPath: dir.appendingPathComponent("vault").path)
        try store.saveConfig(cfg)
        let engine = HarnessEngine(configStore: store)

        let conv = ConversationRef(platform: .slack, workspace: "acme", conversationId: "client-1", title: "#client-delivery", kind: .channel)
        _ = try await engine.labelConversation(conversation: conv, digit: 2) // work_client

        let brief = await engine.briefRoomBeforeDraft(
            conversation: conv,
            window: [WindowMessage(who: "them", sender: "Carlos", text: "Preciso saber agora: fechamos agora pelo mesmo valor?")],
            localTimeISO: "2026-12-15T15:00:00Z"
        )
        XCTAssertEqual(brief.voiceMode, "LEADER")
        XCTAssertGreaterThan(brief.recommendedWaitMinutes, 0)
        XCTAssertTrue(brief.signalCodes.contains(.decisionPressure))
        XCTAssertTrue(brief.suggestedReply.lowercased().contains("calma"))
    }

    func testVaultSyncClientAESGCMRoundTripAndTamperRejection() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let vault = SecondBrainVault(vaultPath: dir.appendingPathComponent("vault").path)
        try vault.upsertMemory(MemoryItem(
            kind: .context,
            title: "Project Alpha deadline",
            content: "Target date is Friday 18:00 BRT.",
            tags: ["work", "alpha"]
        ))
        try vault.upsertOpenLoop(OpenLoopItem(
            area: .love,
            personOrRoom: "Partner",
            title: "Book weekend dinner",
            details: "Confirm quiet spot",
            status: .open
        ))

        let bundle = vault.exportBundle()
        let keyB64 = VaultSyncClient.generateSyncKeyBase64()
        let envelope = try VaultSyncClient.encryptBundle(bundle, vaultId: "test-vault", version: 1, keyBase64: keyB64)

        XCTAssertFalse(envelope.ciphertextB64.contains("Project Alpha"))
        XCTAssertFalse(envelope.ciphertextB64.contains("Book weekend dinner"))

        let decrypted = try VaultSyncClient.decryptBundle(envelope, keyBase64: keyB64)
        XCTAssertEqual(decrypted.memories.count, bundle.memories.count)
        XCTAssertEqual(decrypted.openLoops.count, bundle.openLoops.count)
        XCTAssertEqual(decrypted.openLoops.first?.title, "Book weekend dinner")

        // Tampered tag must fail AES-GCM authentication
        var tampered = envelope
        tampered.tagB64 = Data(repeating: 0, count: 16).base64EncodedString()
        XCTAssertThrowsError(try VaultSyncClient.decryptBundle(tampered, keyBase64: keyB64))

        // Wrong key must fail decryption
        let wrongKey = VaultSyncClient.generateSyncKeyBase64()
        XCTAssertThrowsError(try VaultSyncClient.decryptBundle(envelope, keyBase64: wrongKey))
    }

    func testLocalHTTPBridgeRejectsNullAndPrefixSpoofOriginsAndHidesVaultPathFromHealth() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configStore = ConfigStore(configDirectory: dir.appendingPathComponent("cfg"))
        let vault = SecondBrainVault(vaultPath: dir.appendingPathComponent("secret-vault-path").path)
        let engine = HarnessEngine(configStore: configStore, vault: vault)
        let port: UInt16 = UInt16.random(in: 49200...59000)
        let bridge = LocalHTTPBridge(engine: engine, port: port, authToken: "tok-test-12345")
        try bridge.start()
        defer { bridge.stop() }
        try await Task.sleep(for: .milliseconds(150))

        // 1. Origin: null (sandboxed iframe) MUST be rejected with 403
        var nullReq = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/health")!)
        nullReq.setValue("null", forHTTPHeaderField: "Origin")
        let (_, nullResp) = try await URLSession.shared.data(for: nullReq)
        XCTAssertEqual((nullResp as? HTTPURLResponse)?.statusCode, 403)

        // 2. Prefix-spoofed Origin: http://localhost.evil.com MUST be rejected with 403
        var spoofReq = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/health")!)
        spoofReq.setValue("http://localhost.evil.com", forHTTPHeaderField: "Origin")
        let (_, spoofResp) = try await URLSession.shared.data(for: spoofReq)
        XCTAssertEqual((spoofResp as? HTTPURLResponse)?.statusCode, 403)

        // 3. Valid chrome-extension Origin on unauthenticated /v1/health succeeds WITHOUT leaking vaultPath
        var okReq = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/health")!)
        okReq.setValue("chrome-extension://abcdefghijklmnop", forHTTPHeaderField: "Origin")
        let (okData, okResp) = try await URLSession.shared.data(for: okReq)
        XCTAssertEqual((okResp as? HTTPURLResponse)?.statusCode, 200)
        let okBody = String(decoding: okData, as: UTF8.self)
        XCTAssertFalse(okBody.contains("secret-vault-path"))
        XCTAssertFalse(okBody.contains("vaultPath"))
        XCTAssertTrue(okBody.contains("stealthMode"))
    }
}
