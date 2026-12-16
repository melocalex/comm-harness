import Foundation

public struct HarnessRuntimeState: Codable, Sendable {
    public var stealthMode: Bool
    public var stealthModeChangedAt: Date?
    public var panicMode: Bool
    public var burstEnabled: Bool
    public var decisionHelperEnabled: Bool
    public var provider: LLMProviderKind
    public var model: String
    public var hasCloudKey: Bool
    public var vaultPath: String
    public var bridgePort: UInt16
    public var memoryCount: Int
    public var openDecisionCount: Int
    public var profileCount: Int
}

public struct ParkedDraft: Codable, Sendable {
    public var entityKey: String
    public var title: String
    public var text: String
    public var parkedUntil: Date
    public var expiresAt: Date
}

/// Unified Core actor shared by the macOS Slack Desktop app, Scratchpad, and Chrome Extension HTTP bridge.
public actor HarnessEngine {
    private let configStore: ConfigStore
    private var config: AppConfig
    private var vault: SecondBrainVault
    private var rag: SecondBrainRAG
    private let historyStore: LocalHistoryStore?
    private let tier0: Tier0Engine
    private let llm: LLMRouter

    private var stealthModeChangedAt: Date = Date()
    private var panicMode: Bool = false
    private var pausedUntil: [String: Date] = [:] // per conversation, auto-expires (never disables C3)
    private var parkedDrafts: [String: ParkedDraft] = [:] // RAM-only, 15-min TTL after park expires

    public init(configStore: ConfigStore = ConfigStore(), vault: SecondBrainVault? = nil, historyStore: LocalHistoryStore? = nil) {
        self.configStore = configStore
        let loaded = configStore.loadConfig()
        self.config = loaded
        let v = vault ?? SecondBrainVault(vaultPath: loaded.vaultPath)
        self.vault = v
        self.rag = SecondBrainRAG(vault: v)
        self.historyStore = historyStore ?? (try? LocalHistoryStore())
        self.tier0 = Tier0Engine()
        self.llm = LLMRouter()
    }

    // MARK: - Config & Mode Controls

    public func currentConfig() -> AppConfig { config }

    public func updateConfig(_ newConfig: AppConfig) throws {
        let vaultChanged = newConfig.vaultPath != config.vaultPath
        self.config = newConfig
        try configStore.saveConfig(newConfig)
        if vaultChanged {
            self.vault = SecondBrainVault(vaultPath: newConfig.vaultPath)
            self.rag = SecondBrainRAG(vault: self.vault)
        }
    }

    public func runtimeState() -> HarnessRuntimeState {
        let mems = vault.loadMemories()
        let openDecs = vault.loadDecisions().filter { $0.status == .open || $0.status == .waiting }
        let profiles = vault.loadProfiles()
        return HarnessRuntimeState(
            stealthMode: config.stealthMode,
            stealthModeChangedAt: stealthModeChangedAt,
            panicMode: panicMode,
            burstEnabled: config.burstEnabled,
            decisionHelperEnabled: config.decisionHelperEnabled,
            provider: config.provider,
            model: config.model,
            hasCloudKey: !config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            vaultPath: vault.vaultURL.path,
            bridgePort: config.bridgePort,
            memoryCount: mems.count,
            openDecisionCount: openDecs.count,
            profileCount: profiles.count
        )
    }

    public func setStealthMode(_ enabled: Bool) {
        if config.stealthMode != enabled {
            stealthModeChangedAt = Date()
        }
        config.stealthMode = enabled
        try? configStore.saveConfig(config)
    }

    public func toggleStealthMode() -> Bool {
        setStealthMode(!config.stealthMode)
        return config.stealthMode
    }

    public func setPanicMode(_ enabled: Bool) {
        panicMode = enabled
        if enabled {
            configStore.appendTelemetry(TelemetryEvent(kind: "panic", domain: .unknown, severity: .c0))
        }
    }

    public func pauseConversation(entityKey: String, minutes: Int = 60) {
        pausedUntil[entityKey.lowercased()] = Date().addingTimeInterval(TimeInterval(minutes * 60))
    }

    public func releaseBurst(entityKey: String, minutes: Int = 10) {
        tier0.releaseBurst(entityKey: entityKey, minutes: minutes)
    }

    public func parkDraft(entityKey: String, title: String, text: String, minutes: Int = 20) {
        let now = Date()
        let until = now.addingTimeInterval(TimeInterval(minutes * 60))
        parkedDrafts[entityKey.lowercased()] = ParkedDraft(
            entityKey: entityKey,
            title: title,
            text: text,
            parkedUntil: until,
            expiresAt: until.addingTimeInterval(15 * 60)
        )
        configStore.appendTelemetry(TelemetryEvent(kind: "decision_wait", domain: .unknown, severity: .c1))
    }

    /// One user action produces one wait event. Private drafts never enter the synced decision log.
    public func parkFromGate(entityKey: String, title: String, text: String, minutes: Int) throws {
        parkDraft(entityKey: entityKey, title: title, text: text, minutes: minutes)
        guard !config.stealthMode else { return }
        try vault.upsertDecision(DecisionRecord(
            title: "Parked in \(title)", situation: text, entityKey: entityKey,
            choice: .wait, status: .waiting, reasoning: "Parked for \(minutes)m from pre-send gate",
            waitUntil: Date().addingTimeInterval(TimeInterval(minutes * 60))
        ))
        rag = SecondBrainRAG(vault: vault)
    }

    public func getParkedDraft(entityKey: String) -> ParkedDraft? {
        pruneParked()
        return parkedDrafts[entityKey.lowercased()]
    }

    private func pruneParked() {
        let now = Date()
        parkedDrafts = parkedDrafts.filter { $0.value.expiresAt > now }
    }

    // MARK: - Audience Labeling

    public func labelConversation(
        conversation: ConversationRef,
        digit: Int,
        applyToContainer: Bool = false,
        ifThenRule: String? = nil
    ) throws -> AudienceProfile {
        let targetKey = (applyToContainer ? conversation.containerKey : nil) ?? conversation.entityKey
        let displayName = applyToContainer ? (conversation.workspace ?? conversation.title) : conversation.title

        if digit == 7 {
            var existing = AudienceResolver(profiles: vault.loadProfiles(), defaultWorkPrivacyBand: config.workPrivacyBand).resolve(conversation)
            existing.key = targetKey
            existing.displayName = displayName
            existing.isIncidentChannel = true
            existing.source = .user
            existing.confidence = 1.0
            existing.updatedAt = Date()
            try vault.upsertProfile(existing)
            return existing
        }

        guard let domain = Domain.fromShortcutDigit(digit) else {
            throw NSError(domain: "CommHarness", code: 400, userInfo: [NSLocalizedDescriptionKey: "Invalid domain digit (expected 1..7)"])
        }

        let profile = AudienceProfile(
            key: targetKey,
            displayName: displayName,
            domain: domain,
            powerDynamic: domain.defaultPowerDynamic,
            privacyBand: domain.sphere == .work ? config.workPrivacyBand : .redactedCloud,
            source: .user,
            confidence: 1.0,
            toneEnvelope: ToneEnvelope.default(for: domain),
            isIncidentChannel: false,
            ifThenRule: ifThenRule,
            updatedAt: Date()
        )
        try vault.upsertProfile(profile)
        return profile
    }

    public func listProfiles() -> [AudienceProfile] {
        vault.loadProfiles()
    }

    public func upsertAudienceProfile(_ profile: AudienceProfile) throws {
        try vault.upsertProfile(profile)
    }

    // MARK: - Evaluation Pipeline

    public func evaluate(_ request: EvaluateRequest) async -> EvaluationDecision {
        let resolver = AudienceResolver(profiles: vault.loadProfiles(), defaultWorkPrivacyBand: config.workPrivacyBand)
        let audience = resolver.resolve(request.conversation)

        if panicMode {
            let presentation = StealthCopy.buildPresentation(
                verdict: .green, severity: .c0, action: .pass, findings: [], audience: audience, stealthMode: config.stealthMode
            )
            return EvaluationDecision(
                verdict: .green, severity: .c0, action: .pass, reasons: [], roomHeat: .calm,
                myUnansweredCount: 0, audience: audience, presentation: presentation
            )
        }

        let evalDate = request.localTimeISO.flatMap { ISO8601DateFormatter().date(from: $0) } ?? Date()
        let tier0Out = tier0.evaluate(request: request, audience: audience, config: config, now: evalDate)

        // Query portable Second Brain RAG for relevant memories & past decisions
        let ragQuery = ([request.draft] + request.window.suffix(3).map { $0.text }).joined(separator: " ")
        let recalled = rag.search(
            query: ragQuery,
            entityKey: request.conversation.entityKey,
            domain: audience.domain,
            limit: 4
        )

        var findings = tier0Out.findings
        var severity = tier0Out.severity
        var heat = tier0Out.roomHeat
        var decisionPressure = tier0Out.decisionPressureDetected
        var evaluatedByLLM = false

        let isPaused = (pausedUntil[request.conversation.entityKey.lowercased()] ?? .distantPast) > Date()

        // Run Tier 1 LLM classification if requested, not C3 already, not paused, and draft has substance
        if request.useLLM && !isPaused && severity < .c3 && request.draft.trimmingCharacters(in: .whitespacesAndNewlines).count >= 8 {
            if let llmOut = await llm.classify(
                request: request,
                audience: audience,
                memories: recalled,
                voiceGuide: vault.loadVoiceMarkdown(),
                config: config
            ) {
                evaluatedByLLM = true
                if llmOut.theirTone == "heated" && heat == .calm {
                    heat = .warm
                }
                if llmOut.decisionPressure {
                    decisionPressure = true
                    if !findings.contains(where: { $0.code == .decisionPressure }) {
                        findings.append(ReasonFinding(code: .decisionPressure, detail: "detected by second brain"))
                    }
                }
                for code in llmOut.reasonCodes where !findings.contains(where: { $0.code == code }) {
                    findings.append(ReasonFinding(code: code))
                    let mapped = severityFor(code: code, audience: audience)
                    if mapped > severity { severity = mapped }
                }
            }
        }

        // Pause suppresses C1/C2/burst, NEVER C3
        if isPaused && severity < .c3 {
            let presentation = StealthCopy.buildPresentation(
                verdict: .green, severity: .c0, action: .pass, findings: [], audience: audience, stealthMode: config.stealthMode
            )
            return EvaluationDecision(
                verdict: .green, severity: .c0, action: .pass, reasons: [], roomHeat: heat,
                myUnansweredCount: tier0Out.myUnansweredCount, audience: audience,
                presentation: presentation, recalledMemories: recalled, evaluatedByLLM: evaluatedByLLM
            )
        }

        // Determine final verdict & gate action
        let verdict: VerdictColor
        let action: GateAction
        var cooldown = 0

        if severity == .c3 {
            verdict = .red
            action = .interceptHardC3
            cooldown = 10
        } else if severity == .c2 {
            verdict = .red
            action = .interceptPanel
            cooldown = 5
        } else if tier0Out.burstShouldHold {
            verdict = .yellow
            action = .holdBurstNewline
            cooldown = 5
        } else if decisionPressure && config.decisionHelperEnabled {
            verdict = .yellow
            action = .offerWaitDecision
        } else if severity == .c1 {
            verdict = .yellow
            action = .warnChip
        } else {
            verdict = .green
            action = .pass
        }

        let presentation = StealthCopy.buildPresentation(
            verdict: verdict,
            severity: severity,
            action: action,
            findings: findings,
            audience: audience,
            stealthMode: config.stealthMode
        )

        var decisionSupport: DecisionSuggestion? = nil
        if decisionPressure && config.decisionHelperEnabled {
            let langSample = ([request.draft] + request.window.suffix(3).map(\.text)).joined(separator: " ")
            decisionSupport = DecisionSuggestion(
                detected: true,
                prompt: config.stealthMode
                    ? "Defer or buy time?"
                    : "You're being put on the spot. Waiting is an option — act now, buy time, or park it.",
                waitReplyOption: StealthCopy.defaultBuyTimeReply(draft: langSample, audience: audience),
                suggestedWaitMinutes: 60,
                relatedMemories: recalled
            )
        }

        if action == .holdBurstNewline && request.isSendIntent {
            configStore.appendTelemetry(TelemetryEvent(kind: "burst_hold", domain: audience.domain, severity: severity, reasonCodes: findings.map(\.code)))
        }

        return EvaluationDecision(
            verdict: verdict,
            severity: severity,
            action: action,
            reasons: findings,
            roomHeat: heat,
            myUnansweredCount: tier0Out.myUnansweredCount,
            audience: audience,
            presentation: presentation,
            ifThenReminder: audience.ifThenRule,
            decisionSupport: decisionSupport,
            recalledMemories: recalled,
            cooldownSeconds: cooldown,
            evaluatedByLLM: evaluatedByLLM
        )
    }

    public func rewrite(_ request: EvaluateRequest, mode: String = "minimal_edit") async -> RewriteResult {
        let resolver = AudienceResolver(profiles: vault.loadProfiles(), defaultWorkPrivacyBand: config.workPrivacyBand)
        let audience = resolver.resolve(request.conversation)
        let recalled = rag.search(query: request.draft, entityKey: request.conversation.entityKey, domain: audience.domain, limit: 4)
        let personalization = resolvePersonalization(for: request.conversation, audience: audience, queryIncoming: request.window.last?.text ?? request.draft)
        return await llm.rewrite(
            request: request,
            audience: audience,
            memories: recalled,
            voiceGuide: vault.loadVoiceMarkdown(),
            mode: mode,
            config: config,
            personalization: personalization
        )
    }

    public func resolvePersonalization(
        for conversation: ConversationRef,
        audience: AudienceProfile,
        queryIncoming: String
    ) -> PersonalizationContext? {
        guard let historyStore else { return nil }
        let scope: AccountIsolationScope = audience.domain.sphere == .work ? .work : .personal
        let visibility: ConversationVisibility = {
            if conversation.platform == .other {
                return conversation.kind == .dm ? .emailDirect : .emailGroup
            }
            switch conversation.kind {
            case .dm:
                return .privateDM
            case .group, .channel:
                return audience.domain == .workClient ? .externalGroup : .internalGroup
            }
        }()
        return historyStore.resolveScopedPersonalization(
            platform: conversation.platform,
            workspace: conversation.workspace,
            conversationId: conversation.conversationId,
            conversationTitle: conversation.title,
            scope: scope,
            visibility: visibility,
            queryIncoming: queryIncoming,
            limit: 3
        )
    }

    /// Inspectable, reversible learning from an accepted rewrite (skipped in Stealth mode).
    public func recordAcceptedRewrite(
        conversation: ConversationRef,
        originalDraft: String,
        acceptedText: String
    ) {
        guard !config.stealthMode, let historyStore else { return }
        let resolver = AudienceResolver(profiles: vault.loadProfiles(), defaultWorkPrivacyBand: config.workPrivacyBand)
        let audience = resolver.resolve(conversation)
        let scope: AccountIsolationScope = audience.domain.sphere == .work ? .work : .personal
        let source: HistorySourceKind = {
            switch conversation.platform {
            case .slack: return .slackExport
            case .whatsapp: return .whatsappTxt
            case .telegram: return .telegramJson
            case .other: return .gmailMbox
            case .discord: return .slackExport
            }
        }()
        let visibility: ConversationVisibility = conversation.kind == .dm
            ? .privateDM
            : (audience.domain == .workClient ? .externalGroup : .internalGroup)
        let acct = "\(source.rawValue)/\(scope.rawValue)/\((conversation.workspace ?? "default").lowercased())"
        let lang = StealthCopy.detectLanguage(acceptedText)
        _ = try? historyStore.recordAcceptedSuggestion(
            source: source,
            accountId: acct,
            scope: scope,
            conversationId: conversation.conversationId,
            conversationTitle: conversation.title,
            visibility: visibility,
            acceptedText: acceptedText,
            language: lang
        )
    }

    public func adviseDecision(
        conversation: ConversationRef?,
        situation: String,
        draft: String = ""
    ) async -> LLMDecisionAdvice {
        let resolver = AudienceResolver(profiles: vault.loadProfiles(), defaultWorkPrivacyBand: config.workPrivacyBand)
        let audience = conversation.map { resolver.resolve($0) } ?? AudienceProfile(key: "general", displayName: "General", domain: .unknown)
        let recalled = rag.search(query: "\(situation) \(draft)", entityKey: conversation?.entityKey, domain: audience.domain, limit: 5)
        return await llm.adviseDecision(
            situation: situation,
            draft: draft,
            audience: audience,
            memories: recalled,
            voiceGuide: vault.loadVoiceMarkdown(),
            config: config
        )
    }

    public func runCoachDrill(drill: CoachDrill, userResponse: String) async -> CoachFeedback {
        let recalled = rag.search(query: "\(drill.category) \(drill.prompt) \(userResponse)", domain: drill.domain, limit: 4)
        let feedback = await llm.evaluateCoachDrill(
            drill: drill,
            userResponse: userResponse,
            memories: recalled,
            voiceGuide: vault.loadVoiceMarkdown(),
            config: config
        )
        // Store a concise longitudinal lesson in the portable vault if scores were evaluated
        if !feedback.scores.isEmpty {
            let scoreStr = feedback.scores.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)/10" }.joined(separator: ", ")
            let mem = MemoryItem(
                kind: .lesson,
                title: "Coach drill · \(drill.category)",
                content: "\(feedback.whatWentWrong) | Scores: \(scoreStr)",
                tags: ["coach", drill.id, drill.domain.rawValue],
                domain: drill.domain,
                importance: 3
            )
            try? vault.upsertMemory(mem)
            self.rag = SecondBrainRAG(vault: vault)
        }
        return feedback
    }

    public func simulateCounterpartyReply(
        personaName: String,
        personaRole: String,
        personaInstructions: String,
        language: String,
        history: [WindowMessage],
        userAction: String = "sent"
    ) async -> LLMRouter.SimulatedReplyResult {
        await llm.simulateCounterpartyReply(
            personaName: personaName,
            personaRole: personaRole,
            personaInstructions: personaInstructions,
            language: language,
            history: history,
            userAction: userAction,
            config: config
        )
    }

    /// Proactive pre-draft room reading: evaluates the room BEFORE the user starts typing,
    /// recommending how long to wait and drafting a ready-to-use natural answer.
    public func briefRoomBeforeDraft(
        conversation: ConversationRef,
        window: [WindowMessage],
        localTimeISO: String? = nil
    ) async -> ProactiveRoomBrief {
        let resolver = AudienceResolver(profiles: vault.loadProfiles(), defaultWorkPrivacyBand: config.workPrivacyBand)
        let audience = resolver.resolve(conversation)

        let evalDate = localTimeISO.flatMap { ISO8601DateFormatter().date(from: $0) } ?? Date()
        let t0 = tier0.evaluate(
            request: EvaluateRequest(conversation: conversation, draft: "", window: window, isSendIntent: false, useLLM: false, localTimeISO: localTimeISO),
            audience: audience,
            config: config,
            now: evalDate
        )

        let ragQuery = ([conversation.title] + conversation.participantNames + window.suffix(4).map(\.text)).joined(separator: " ")
        let recalled = rag.search(query: ragQuery, entityKey: conversation.entityKey, domain: audience.domain, limit: 5)

        return await llm.briefRoomBeforeDraft(
            conversation: conversation,
            window: window,
            audience: audience,
            tier0Signals: t0.findings.map(\.code),
            memories: recalled,
            voiceGuide: vault.loadVoiceMarkdown(),
            config: config
        )
    }

    public func recordMessageSent(conversation: ConversationRef, outcomeKind: String = "clean_send") {
        tier0.recordSent(entityKey: conversation.entityKey)
        let resolver = AudienceResolver(profiles: vault.loadProfiles(), defaultWorkPrivacyBand: config.workPrivacyBand)
        let audience = resolver.resolve(conversation)
        configStore.appendTelemetry(TelemetryEvent(kind: outcomeKind, domain: audience.domain, severity: .c0))
    }

    public func recordFalsePositive(conversation: ConversationRef) {
        let resolver = AudienceResolver(profiles: vault.loadProfiles(), defaultWorkPrivacyBand: config.workPrivacyBand)
        let audience = resolver.resolve(conversation)
        configStore.appendTelemetry(TelemetryEvent(kind: "false_positive", domain: audience.domain, severity: .c1))
    }

    public func telemetrySummary(days: Int = 7) -> TelemetrySummary {
        configStore.summarizeTelemetry(days: days)
    }

    // MARK: - Second Brain Memories, Decisions & Portable Sync

    public func listMemories() -> [MemoryItem] {
        vault.loadMemories()
    }

    public func addMemory(_ item: MemoryItem) throws -> MemoryItem {
        try vault.upsertMemory(item)
        self.rag = SecondBrainRAG(vault: vault)
        return item
    }

    public func searchSecondBrain(query: String, entityKey: String? = nil, domain: Domain? = nil, limit: Int = 6) -> [RetrievedMemory] {
        rag.search(query: query, entityKey: entityKey, domain: domain, limit: limit)
    }

    public func listDecisions() -> [DecisionRecord] {
        vault.loadDecisions()
    }

    public func listOpenLoops() -> [OpenLoopItem] {
        vault.loadOpenLoops()
    }

    public func saveOpenLoop(_ item: OpenLoopItem) throws -> OpenLoopItem {
        try vault.upsertOpenLoop(item)
        self.rag = SecondBrainRAG(vault: vault)
        return item
    }

    public func saveDecision(_ record: DecisionRecord) throws -> DecisionRecord {
        try vault.upsertDecision(record)
        self.rag = SecondBrainRAG(vault: vault)
        if record.choice == .wait || record.choice == .noAction {
            configStore.appendTelemetry(TelemetryEvent(kind: "decision_wait", domain: record.domain ?? .unknown, severity: .c1))
        }
        return record
    }

    public func loadVoiceMarkdown() -> String {
        vault.loadVoiceMarkdown()
    }

    public func saveVoiceMarkdown(_ markdown: String) throws {
        try vault.saveVoiceMarkdown(markdown)
        self.rag = SecondBrainRAG(vault: vault)
    }

    public func exportPortableVault() -> PortableVaultBundle {
        vault.exportBundle()
    }

    public func importPortableVault(_ bundle: PortableVaultBundle) throws -> VaultMergeSummary {
        let summary = try vault.importAndMerge(bundle)
        self.rag = SecondBrainRAG(vault: vault)
        return summary
    }

    public func extractSecondBrainUpdates(
        conversation: ConversationRef,
        window: [WindowMessage]
    ) async -> ExtractedSecondBrainUpdates {
        let resolver = AudienceResolver(profiles: vault.loadProfiles(), defaultWorkPrivacyBand: config.workPrivacyBand)
        let audience = resolver.resolve(conversation)
        return await llm.extractSecondBrainUpdates(
            conversation: conversation,
            window: window,
            audience: audience,
            existingOpenLoops: vault.loadOpenLoops(),
            config: config
        )
    }

    public func applyExtractedUpdates(_ updates: ExtractedSecondBrainUpdates) throws -> VaultMergeSummary {
        var addedLoops = 0
        var updatedLoops = 0
        var addedMems = 0

        for loop in updates.newOpenLoops {
            try vault.upsertOpenLoop(loop)
            addedLoops += 1
        }
        if !updates.solvedLoopIds.isEmpty {
            let existing = vault.loadOpenLoops()
            for var loop in existing where updates.solvedLoopIds.contains(loop.id) {
                loop.status = .solved
                loop.resolutionNote = "Resolved in chat"
                try vault.upsertOpenLoop(loop)
                updatedLoops += 1
            }
        }
        for mem in updates.newMemories {
            try vault.upsertMemory(mem)
            addedMems += 1
        }

        self.rag = SecondBrainRAG(vault: vault)
        return VaultMergeSummary(
            profilesAdded: 0, profilesUpdated: 0,
            memoriesAdded: addedMems, memoriesUpdated: 0,
            decisionsAdded: 0, decisionsUpdated: 0,
            openLoopsAdded: addedLoops, openLoopsUpdated: updatedLoops
        )
    }

    public func syncPush(serverURLOverride: String? = nil) async throws -> SyncStatusResult {
        let url = serverURLOverride ?? config.syncServerURL
        let bundle = vault.exportBundle()
        return try await VaultSyncClient.push(
            bundle: bundle,
            syncServerURL: url,
            vaultId: config.syncVaultId,
            syncKeyBase64: config.syncKeyBase64,
            authToken: config.syncAuthToken
        )
    }

    public func syncPull(serverURLOverride: String? = nil) async throws -> SyncStatusResult {
        let url = serverURLOverride ?? config.syncServerURL
        let (bundle, version) = try await VaultSyncClient.pull(
            syncServerURL: url,
            vaultId: config.syncVaultId,
            syncKeyBase64: config.syncKeyBase64,
            authToken: config.syncAuthToken
        )
        let summary = try vault.importAndMerge(bundle)
        self.rag = SecondBrainRAG(vault: vault)
        return SyncStatusResult(ok: true, direction: "pull", version: version, mergeSummary: summary, message: "Pulled and merged encrypted vault.")
    }

    public func pairingPayload() -> PairingPayload {
        // Persist generated sync key/vaultId on first access so Mac & Android always share them
        try? configStore.saveConfig(config)
        let host = Host.current().addresses.first(where: { $0.contains(".") && !$0.hasPrefix("127.") }) ?? "127.0.0.1"
        return PairingPayload(
            macBridgeURL: "http://\(host):\(config.bridgePort)",
            bridgeToken: config.bridgeToken,
            syncServerURL: config.syncServerURL,
            syncVaultId: config.syncVaultId,
            syncKeyBase64: config.syncKeyBase64,
            syncAuthToken: config.syncAuthToken,
            model: config.model
        )
    }

    private func severityFor(code: ReasonCode, audience: AudienceProfile) -> SeverityClass {
        switch code {
        case .slurGroup:
            return .c3
        case .insultPerson, .provocation, .threat, .dehumanize, .escalationVsCalm, .ignoredDeescalation, .riskyAttachment:
            return .c2
        case .sloganBinary, .moralHighGround, .rightsShield:
            return audience.riskTier == .high ? .c2 : .c1
        default:
            return .c1
        }
    }
}
