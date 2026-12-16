import XCTest
@testable import CommHarnessCore

final class FullDayContinuityTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cguard-m4-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testM4SyntheticFullDayInboxContradictionsSyncResumeAndDeletedSourceInvalidation() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Today unified inbox: deduplicates identical Slack Desktop + Slack Web thread, excludes withdrawn source
        let overnightQ = TodayInboxItem(
            id: "web-1",
            accountId: "T_ACME",
            platform: "slack_web",
            conversationId: "C_LAUNCH",
            threadId: "1710000100.000100",
            title: "Ana asked: Can we ship Friday?",
            summary: "Direct @mention overnight",
            category: .directQuestion,
            sourceKind: .locallyObserved,
            dueAt: Date().addingTimeInterval(3600),
            impactScore: 5,
            priorityReason: "Direct ask with deadline"
        )
        let desktopDup = TodayInboxItem(
            id: "desktop-1",
            accountId: "T_ACME",
            platform: "slack_desktop",
            conversationId: "C_LAUNCH",
            threadId: "1710000100.000100",
            title: "Ana asked: Can we ship Friday?",
            summary: "Provider-backed thread record",
            category: .directQuestion,
            sourceKind: .providerBacked,
            dueAt: Date().addingTimeInterval(3600),
            impactScore: 5,
            priorityReason: "Direct ask with deadline"
        )
        let withdrawnItem = TodayInboxItem(
            id: "withdrawn-1",
            accountId: "T_ACME",
            platform: "slack_web",
            conversationId: "C_OLD",
            title: "Deleted message question",
            summary: "Source deleted",
            category: .directQuestion,
            sourceKind: .locallyObserved,
            priorityReason: "Deleted",
            withdrawn: true
        )
        let lowPriorityLater = TodayInboxItem(
            id: "later-1",
            accountId: "wa-personal",
            platform: "whatsapp",
            conversationId: "wa-lucas",
            title: "Deferred weekend plan",
            summary: "Waiting",
            category: .deferred,
            sourceKind: .locallyObserved,
            impactScore: 2,
            priorityReason: "Deferred item"
        )

        let inbox = ContinuityEngine.buildTodayInbox(items: [overnightQ, desktopDup, withdrawnItem, lowPriorityLater])
        XCTAssertEqual(inbox.count, 2, "Must deduplicate Slack Desktop + Web thread and drop withdrawn source")
        XCTAssertEqual(inbox.first?.sourceKind, .providerBacked, "Provider-backed record wins deduplication and ranks first")
        XCTAssertEqual(inbox.last?.id, "later-1")

        // 2. Commitments & Contradictions across isolated accounts with same project name
        XCTAssertEqual(ContinuityEngine.classifyCommitmentCandidate(text: "maybe Friday"), .conditionalOffer)
        XCTAssertEqual(ContinuityEngine.classifyCommitmentCandidate(text: "I can't do Friday"), .refusal)
        XCTAssertEqual(ContinuityEngine.classifyCommitmentCandidate(text: "Pode deixar comigo, entrego sexta"), .commitment)

        let existingCommitments = [
            TrackedCommitment(
                accountId: "work-A",
                audienceKey: "client-alpha",
                projectKey: "Project Phoenix",
                owner: "Alex",
                counterparty: "Client Alpha",
                summary: "Ship migration by Friday",
                classification: .commitment,
                deadlineText: "friday",
                status: .accepted,
                sourceLink: "slack://work-A/C1/p1",
                confirmedByUser: true
            ),
            TrackedCommitment(
                accountId: "work-B",
                audienceKey: "client-beta",
                projectKey: "Project Phoenix",
                owner: "Alex",
                counterparty: "Client Beta",
                summary: "Ship separate beta by Tuesday",
                classification: .commitment,
                deadlineText: "tuesday",
                status: .accepted,
                sourceLink: "slack://work-B/C9/p9",
                confirmedByUser: true
            ),
        ]

        let conflictsA = ContinuityEngine.detectContradictions(
            candidateText: "I can't do Friday",
            accountId: "work-A",
            projectKey: "Project Phoenix",
            existing: existingCommitments
        )
        XCTAssertEqual(conflictsA.count, 1)
        XCTAssertEqual(conflictsA.first?.confidence, "confirmed_conflict")
        XCTAssertFalse(conflictsA.first?.privateExplanation.contains("Client Beta") == true, "Must NEVER leak another account/client")

        // Account work-B has no Friday commitment -> zero false conflict!
        let conflictsB = ContinuityEngine.detectContradictions(
            candidateText: "I can't do Friday",
            accountId: "work-B",
            projectKey: "Project Phoenix",
            existing: existingCommitments
        )
        XCTAssertTrue(conflictsB.isEmpty)

        // 3. Deferred Android reply resumed on Mac via AES-256-GCM E2EE sync
        let androidVault = SecondBrainVault(vaultPath: dir.appendingPathComponent("android-vault").path)
        let macVault = SecondBrainVault(vaultPath: dir.appendingPathComponent("mac-vault").path)
        try androidVault.upsertDecision(DecisionRecord(
            title: "Wait 20m — Camila",
            situation: "Late-night exchange deferred from Android",
            choice: .wait,
            status: .waiting,
            reasoning: "Deferred on phone, resume calmly on Mac"
        ))
        let syncKey = VaultSyncClient.generateSyncKeyBase64()
        let encrypted = try VaultSyncClient.encryptBundle(androidVault.exportBundle(), vaultId: "full-day", version: 1, keyBase64: syncKey)
        let decryptedOnMac = try VaultSyncClient.decryptBundle(encrypted, keyBase64: syncKey)
        let mergeSummary = try macVault.importAndMerge(decryptedOnMac)
        XCTAssertEqual(mergeSummary.decisionsAdded, 1)
        XCTAssertTrue(macVault.loadDecisions().contains { $0.title == "Wait 20m — Camila" })

        // 4. Plain-language personal rule compiler + built-in 7 templates + honest Weekly Review denominators
        let compiled = ContinuityEngine.compilePlainLanguageRule("If I'm about to criticize a teammate in public, ask me to review it first.")
        XCTAssertEqual(compiled.audienceFilter, "public_group")
        XCTAssertFalse(compiled.matchingExample.isEmpty)
        XCTAssertFalse(compiled.nonMatchingExample.isEmpty)
        XCTAssertEqual(ContinuityEngine.builtInRuleTemplates.count, 7)

        let weekly = ContinuityEngine.computeWeeklyReview(
            reviewedDrafts: 42,
            holds: 5,
            rewritesAccepted: 4,
            overrides: 1,
            selfReportedRegrets: 0,
            ratings: [.helpful, .helpful, .falseAlarm],
            unwantedSoftening: 1,
            missedHostility: 0,
            openCommitments: 3
        )
        XCTAssertEqual(weekly.ratedWarningsCount, 3)
        XCTAssertEqual(weekly.falseAlarmsCount, 1)
        XCTAssertEqual(weekly.unwantedSofteningCount, 1)
        XCTAssertTrue(weekly.sampleCoverageNote.contains("42 drafts"))
    }
}
