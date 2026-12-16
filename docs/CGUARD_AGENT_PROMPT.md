# CGuard implementation handoff

You are the lead engineer and product designer taking over CGuard. Work directly in the existing project at `/Users/alex/Projects/comm-harness`. Implement, run, test, and document the remaining product. Start making changes during this session. A plan alone is insufficient.

## 1. What I want as the owner

I’m Alex. I write fast, switch between English and Brazilian Portuguese, and sometimes send several fragments when one considered message would work better. Help me write better English without making me sound corporate. My bigger goal is to catch myself before I insult someone, escalate a conversation, overwhelm them with messages, or commit under pressure.

I want to keep using Slack Desktop, Slack Web, WhatsApp Web, Telegram Web, Gmail, and Android. CGuard belongs beside the field where I am typing. I also want a polished native dashboard for understanding patterns and managing relationships, rules, and integrations. The only place CGuard should look like a chatbot is the optional practice simulator.

An ideal interaction takes one glance. If my draft is fine, stay quiet. If the English needs work, offer a small optional edit. If the message is risky, interrupt the send in a way I can understand, give me one useful alternative, and make it easy to wait. I always decide what gets sent.

## 2. Start here, in order

1. Confirm the project path, branch, git status, tracked changes, and untracked files. This checkout contains substantial unfinished work. Preserve it. If working on another machine, confirm that the untracked extension scripts, tests, icon generator, Android receiver, and guide were transferred. Do not reset, clean, or overwrite the checkout. Don't assume a fresh clone contains the work.
2. Read `docs/CGUARD.md` first. Then read `docs/COACH_PROMPT.md`, `docs/PORTABLE_VAULT_AND_ANDROID.md`, the relevant sections of `comm-harness-spec-v0.2.md`, and the README. Use v0.1 only for missing historical context. Treat older feature claims as hypotheses to verify. This handoff describes my current priorities.
3. Read `/Users/alex/Desktop/alex-voice-profile.md` and `/Users/alex/Desktop/alex-voice-profile2.md` if available. Extract practical style preferences locally, identify conflicts, and respect explicit corrections. Do not paste these private files into logs, tests, commits, or cloud prompts. If missing, continue using existing preferences and mark the limitation.
4. Inventory the actual running app, installed extension if accessible, bridge owner, signing identity, SDKs, Android tooling and existing tests. Record a baseline before changing anything. Never print bridge tokens, keys, chat history, email addresses, or vault contents.
5. Give a short assessment and reproduce the selected milestone’s highest-risk failure. Continue independent work within that milestone when external access is unavailable.

## 3. Execution contract — choose ONE milestone per run

This file is the sole implementation prompt. The long sections below are a requirements reference, not one sprint. If no milestone is specified, start M0. Read the relevant sections and baseline tests, then implement the selected slice. Do not run every milestone in a single session. End with evidence, limitations and the exact next invocation. No live sends, real history ingestion, account linking or spending during automated verification.

| Invocation | Deliverable | Stop and demonstrate |
| --- | --- | --- |
| M0 | Prove send protection in the packaged Slack Web extension using synthetic fixtures. Diagnose Mac trust read-only. | Clean send exactly once, immediate risky paste plus Enter and click zero sends, safe replace unsent, stale target rejected, offline works. Do not replace installed Mac app. |
| M1 | Day-one local history and identity. Implement section 3A with export adapters and local retrieval. | Four synthetic imports, profile preview, contrasting same-person contexts, repeat import and deletion tests. No cloud or provider credentials required. |
| M2 | Read-only authorized Slack and Gmail connectors, audience verification and native Slack gate. | Demonstrate partial access, verified vs unknown audience, identity mapping, permission loss and supported send routes. Report live blockers separately. |
| M3 | Complete four web adapters, context-aware question navigation, start from intent, quick replies, group and conflict flows. | Pass sections 4–9 and 12A fixtures per surface. Demonstrate two open editors and audience change. |
| M4 | Android protected drafting, native dashboard, continuity, rules, confidentiality and feedback. | Demonstrate the synthetic full day, offline recovery, deletion and capability matrix. |
| M5 | Optional extra sites, cross-device release hardening and packaging. | Report each supported route, actual devices, privacy review, artifacts and rollback. |

Default budget per run: one milestone, one tested vertical slice at a time, zero paid API calls. If the milestone is too large, finish one independently testable slice and report the next failing acceptance case. Use versioned JSON fixtures from M0; implement equivalent behavior in each runtime as it comes into scope. No wholesale engine rewrite. Section 14 applies to the chosen scope only.

### 3A. Day-one personalization from history

Goal: before my first live message, show examples of how I normally write to this specific person in this specific setting. Retrieval is not model training. No fine-tuning or permanent model updates. Build on SecondBrainRAG and AudienceResolver without dumping private transcripts into the portable plaintext vault.

**Onboarding.** Start with my existing voice guides as general defaults. Let me choose account, workspace, specific conversations, a date range (suggest 90 days), and exclusions. Confirm who I am for each source: Slack workspace plus human user ID (never substitute a bot token identity); WhatsApp account plus self labels/number; Telegram account ID; Gmail account plus confirmed send-as aliases. Let me configure internal domains per organization and confirmed subsidiaries. No guessed company domains. Treat unknown users, aliases, group addresses, membership and authors as unknown. Preview author mapping, date formats, counts, ignored rows and coverage before saving. Isolate work and personal stores. Never auto-link by display name.

**Adapters.** Use local, user-selected files first. Do not scrape hidden history, bypass retention or access rules, open encrypted backups or ask for account passwords. Use synthetic fixtures with fictional identities in version control.

- Slack: ingest authorized Slack export JSON by channel/date with user mapping, timestamps, thread_ts, edits and deletions where available. Explicitly report missing DMs or threads. For M2 use approved read-only access with appropriate scopes, conversations.history, conversations.replies where permitted, conversations.info, paginated conversations.members and users.info. Respect access restrictions, cursors and Retry-After. Separate is_ext_shared (external sharing), is_restricted (guest status) and verified organization identity. None alone proves a complete roster or a person's role. UI evidence is provisional. Test a silent guest and incomplete pagination.
- WhatsApp: accept selected per-chat TXT exports without media, including ZIP wrappers. Handle Android/iOS formats, PT-BR and English dates, multiline bodies, system messages, missing attachments and duplicate display names. Ask when day/month or self identity is ambiguous. No promised automatic personal-account backfill. Support subsequent selected exports.
- Telegram: parse Telegram Desktop JSON for a single chat and multi-chat exports. Preserve peer IDs, from_id, reply IDs, timestamps, mixed text/entity arrays, forwarded origin and service events. Never learn the forwarded author's voice as mine. Report actual export limits.
- Gmail: accept local Takeout MBOX with MIME decoding, thread references, Message-ID and confirmed aliases. For M2 use optional gmail.readonly, users.getProfile, a bounded sent search, then only selected supporting thread context. Explain that a search filter does not limit OAuth permission. Strip signatures, quoted replies, forwarded material, automated mail and newsletters from style samples. Exclude attachments by default.

**Local pipeline.** Validate file type and size, bound decompression, reject unsafe archive paths, stream large files, allow cancel and rollback. Normalize source, account, conversation, visibility, thread, message ID, timestamp/time zone, author, direction, language, quote boundaries and provenance. Deduplicate by scoped provider ID or conservative local fingerprint with overlap handling. Do not erase repeated legitimate “ok” messages. Upsert corrections, remove withdrawn content and invalidate derived entries. An absent item in a partial export is not proof of deletion. Show last successful import and coverage per source.

**Separate voice from context.** Only verified, original outgoing text is a positive style example. Use incoming turns to explain the situation and reciprocity, never as Alex's output. Keep approved preferences above inferred habits. Exclude sensitive strings, boilerplate, regretted sends, unapproved generated replies and abuse from positive examples. Learn length, openings, punctuation, slang, code-switching, directness and typical responses by intent. Distinguish private, group and external settings even with the same person. Allow me to pin and reject examples.

**Retrieval.** Apply account and audience privacy boundaries before ranking. Within that scope retrieve up to three diverse, recent, comparable pairs of incoming ask and my response. Prefer matching intent, channel visibility, language and confirmed relationship. Use the existing lexical index initially. Do not add a vector service without evidence. Fall back to an approved audience template, then my general voice. Sparse data means lower confidence. Never copy historical facts, private names, prices or commitments into an unrelated reply. Keep current facts separate from style. Do not weaken safeguards based on frequent behavior.

**Preview and privacy.** Show “How I write here” with sample count, date range, confidence, editable traits, supporting snippets and a generated or template-based preview before activation. Store selected examples and derived data encrypted locally with OS-protected keys, outside synced folders. Default to discarding staging copies after import. Never alter user originals. No raw history sync, cloud, logs or source control. Provide export of approved preferences only, per-source retention, unlink, purge and rebuild including caches and indexes. Respect workplace policies and third-party privacy.

**M1 acceptance.** Import all four formats twice without duplication. Test two people named Lucas, one person in a DM versus a client group, ambiguous sender, a Gmail alias and quoted reply, mixed PT/EN, an edited Slack thread, two legitimate identical replies, cancelled import and deletion. Withhold later replies from the index and compare suggested style against general defaults. Show why the same “ok” is suitable for an update but ambiguous for an approval. Prove no cross-account retrieval, no incoming message learned as mine, no network traffic during import, and no deleted examples after restart.

### 3B. Product decisions that apply to every milestone

- Local deterministic review is always the first path. Offline use templates and approved examples, or say context is insufficient. Optional local generation via an explicitly configured Ollama model. Cloud off by default; optional Gemini only after separate consent for account, data classes and spending limit. No automatic provider fallback. Store keys in platform secure storage. Initial paid budget zero. Require an explicit cap before enabling paid calls. Target local rule processing p95 below 50 ms on fixtures, never wait on a model in a send callback, time out optional suggestions after 3 seconds and discard stale results.
- Native host failure is fail-open with visible loss of protection wherever the app can still report it. Never promise interception after a crash. A confirmed risky event on a functioning supported route is held locally. In protected drafting mode fail closed on transfer when target, revision or checks are uncertain. Preserve the draft and provide manual recovery. No system-wide lockout.
- Priority: actual safety hold, wrong destination, selected question, optional writing help, proactive suggestions. Only one expanded surface. Hide counts when zero, allow quiet mode, limit unsolicited noncritical nudges to one per room per 15 minutes and three per hour globally. No automatic repeat for a dismissed episode. Requested actions and real holds are exempt.
- Ask once for scoped onboarding choices. Do not interrupt for routine local checks. Reconfirm changes in access, disclosure, destination or cost as needed. No automatic sending. Treat authorization, technical availability and actual test evidence as distinct.

### M3 — start a conversation from an intention

Give me a “Start a conversation” action in the native dashboard and menu bar, the extension popup, supported empty composers and the Android protected editor. It must work with no incoming question, no existing thread and no draft. Keep this a short drafting flow, separate from practice. Demonstrate both starting from a person and starting from a goal.

1. **Capture intent.** Ask “What do you want to say or achieve?” Accept a rough thought in my own words. Keep this private planning text separate from the outgoing draft. Never paste my instructions, relationship notes or private reasoning into the host app. Let me optionally specify the recipient, desired outcome, language, tone and urgency. Ask one focused follow-up only when missing information materially affects the message.
2. **Choose the destination.** If I opened a composer, show its actual account, workspace, recipient and audience. If I started from the dashboard, let me pick a person or group before choosing an app. Disambiguate duplicate names. Allow a preview with an unknown recipient, but require a verified destination before insertion. Do not assume the currently open chat is the intended one.
3. **Use relevant context.** Consult confirmed relationship preferences, accessible recent exchanges, prior promises and unresolved items for this audience. Show a short “Why this approach?” explanation with source links where possible. Distinguish my description from verified history. With no history, use my stated goal and show that limitation. Never invent familiarity or transfer private details between rooms.
4. **Recommend an approach.** Consider private DM, public group, email, call or waiting. Explain the most important tradeoff in one sentence. Keep personal correction private, preserve necessary operational information for the group, and offer call preparation for sensitive topics. Timing advice must use available evidence. Never schedule a call, create a reminder or switch audiences without my choice.
5. **Draft the opening.** Give one concise, editable opener in my voice, in the intended language, with a concrete next step when appropriate. Offer More direct, Softer, Shorter, Write my own, Prepare for call and Remind me later. Call preparation should provide a short opener, key points and questions, without dialing. If I change tone, preserve facts, boundaries, uncertainty and my edits. Avoid unsolicited promises or apologies.
6. **Hand off safely.** Show the exact destination and preview together. “Open conversation” navigates only. “Use draft” inserts only after checking the live destination again. Preserve existing text and offer merge, replace or cancel. If the app cannot reliably open or verify the recipient, keep the preview and offer explicit copy. No automatic send. Apply the usual send checks even to CGuard-generated text.

**Required demonstration:** I enter “I need to talk to Lucas about his missed deadlines without making him defensive.” There are two people named Lucas and a public engineering channel open. Let me choose the right Lucas, suggest a private DM, and keep my planning text out of the public composer. For a confirmed casual PT-BR relationship, a possible opener is “Lucas, queria entender contigo o que aconteceu com os últimos prazos. Tem alguma coisa te bloqueando que a gente pode resolver?” Let me make it firmer, write my own version, prepare a call or defer. Verify zero sends, no change to the channel draft and no insertion into the wrong DM.

Also test a first introduction with no history, following up on an overdue answer, apologizing, negotiating scope, declining a request, setting a personal boundary and reopening a tense conversation. Test recipient changes during generation, unavailable history, a pre-existing draft, private intent that must never appear in the outgoing text, and offline behavior. Report support per surface for intent capture, recipient lookup, navigation, verified insertion and manual fallback.

### M3 companion deliverable — navigate questions before typing

Build this alongside send protection. A warning panel alone does not meet the product requirement. Demonstrate the entire workflow in a busy Slack group and a WhatsApp group, then carry the interaction to Telegram, Gmail, native Slack and Android wherever supported. Report coverage separately for each.

**When I enter a conversation**, detect the account I am using and the active conversation. Read accessible recent messages and their reply relationships before I start typing. Show a compact, expandable control beside the composer, for example “2 for you · 5 open”. No automatic interruption for ordinary questions. Never commandeer scroll position, mark messages read deliberately, open unrelated rooms or pull an entire account by default.

**When I open Questions**, offer For me, All, Open and Later. Start on For me when there are direct questions. All must include questions addressed to other people and resolved items, with clear labels. Provide a list, previous/next controls, keyboard navigation, a position like “2 of 5”, and Jump to message. Show the asker, timestamp, excerpt, thread or quote, why it surfaced, and any relevant follow-up. Keep my selection stable as new messages arrive. Allow collapsing to the original composer in one action.

**Be honest about history.** Show the scope scanned, such as “Last 42 loaded messages · 1 thread unavailable”. Allow user-initiated loading of earlier messages and thread replies where supported. Deduplicate older pages and remounted rows. Distinguish “nothing found” from “can’t read this room”. Never claim to have checked all history from six visible lines. If full history requires a separately authorized provider integration, document that dependency and deliver the loaded-message experience independently.

**Identify questions and requests.** Include explicit questions, requests without question marks, decisions, approvals, and follow-ups in English, PT-BR and Spanish. Split multi-part asks into individually trackable parts with the same source. Preserve original wording. Do not count quoted copies, rhetorical questions, bot status reports or my own outgoing questions as requests for me. Show outgoing questions separately under All when useful.

**Rank relevance using evidence.** Prioritize verified @mentions of my account, direct replies to my messages, explicit assignments and DMs. Then show likely relevance based on confirmed role, topic ownership or a thread I participate in. Keep group-wide asks discoverable. Distinguish “Asked you”, “May need you” and “Asked someone else”. Treat a shared first name, a CC or a role guess as weak evidence. Let me correct assignment. Never assume I represent everyone in a group.

**Track each ask independently.** Key it by account, conversation, thread, source message and subquestion. Handle edits, deletion, duplicate content, partial answers, a correction to an earlier answer, and a follow-up reopening an issue. Show Open, Possibly answered, Resolved, Later and Dismissed with undo. A reply by someone else may answer the facts but leave my approval pending. A draft, a click or a reaction alone does not prove resolution. Preserve only the minimum local state needed to resume, with deletion and retention controls.

**Give me two equal reply paths beside the selected question.**

1. **Write my own** opens the correct native reply target and keeps my wording. Let me type normally, optionally polish my English, then send my own response through the host app under the usual safeguards. Never require a generated answer.
2. **Draft from context** previews an editable response in my voice and the appropriate language. Use the selected question, parent or quoted message, relevant recent replies, later corrections, my existing draft if I choose, and confirmed preferences. Include a small “Based on” disclosure with links back to supporting messages. Offer Shorten, Adjust tone, Ask for clarification and Buy time. If evidence is incomplete, say what is missing. Never invent progress, figures, approval, a personal excuse or a deadline.

Both paths must preserve an existing unsent draft. Offer insert, explicit replacement or cancel. On Slack, target the correct thread and leave cross-posting off unless I choose it. On WhatsApp and Telegram, use the native quoted reply when available. On Gmail, display Reply versus Reply all and the recipient set. Never silently switch from a thread to the channel or from a private reply to a group. If the target cannot be verified, offer the preview and manual copy. Revalidate the question, latest relevant messages, draft, recipients and thread immediately before applying. Flag changed context and offer refresh without overwriting my edits. Keep all sending deliberate.

Allow selecting multiple related questions for a single draft only when they share the same intended audience and reply destination. Show which parts are covered and which still need my input. Keep unrelated threads separate. If I don’t want to answer now, offer Remind me, Mark handled or Dismiss. Show deferred items on the dashboard with a return link when available.

### Required group demonstration

Use a synthetic group where Ana asks “@Alex, did staging pass? Can we ship Friday?”, Ben asks Jo for logs, Mei says “Staging passed”, then corrects it to “Payments still failing”, and a teammate says “Alex, please review the rollback plan”. Include a duplicate quoted message and an unrelated newer thread.

- Show both parts of Ana’s message and the review request under For me. Show Ben’s question under All. The duplicate quote must not increment counts. The newest unrelated message must not displace my selected question.
- Jump to Ana’s original message. A grounded suggestion could be “Payments are still failing on staging, so I can’t confirm Friday yet.” Show Mei’s correction as evidence. Never imply that Alex approved a release.
- Write a custom reply instead. Switch to the rollback question and back without losing that draft. Verify the correct thread or quote, an unchanged draft in a second composer, and zero sends before an explicit simulated send. Answer only one part and verify the other remains open.
- Repeat with a stale draft suggestion, an account switch, a deleted source, a matching display name, missing history, offline mode and keyboard-only navigation.

### M3 group safeguards — evaluate who can read the reply

Keep two independent answers for every question: who asked me, and who can see my response? A teammate can ask me something in a thread visible to a client. A familiar sender does not make the destination private. Show the destination beside both Write my own and Draft from context. Apply the same checks to my text, generated drafts, edits, replies, forwards and cross-posts.

Use the strongest verified audience constraint across the destination, including silent members. Prefer provider sharing flags, recipient identities, verified organization domains and user-confirmed roles. A channel name or visible speaker list alone cannot prove membership. Distinguish confirmed external, shared channel, sensitive internal role and unknown membership. If the audience changes during review, invalidate the preview and any override. Never expose private profile notes in a public suggestion.

Implement all six scenarios. For each, record the triggering evidence, default action, safe alternative and a negative test. Use one panel and prioritize a genuine disclosure risk over optional stylistic advice.

1. **Mixed audience — Strictest Person Wins.** A verified guest, client, partner, executive or HR participant in a 15-person group activates the stricter Leader / External writing profile. Show “External guest in room” only for confirmed external presence. Distinguish HR or executive presence accurately. Hold internal venting, private infrastructure complaints and audience-inappropriate inside jokes for review. Offer a factual external update or a move to a verified internal destination. Do not suppress an appropriate status update simply because a client is present.
2. **Public correction — Move to DM.** Identify personal blame about a bug, PR or missed deadline. Preview a neutral public response and a separate private draft. Let me confirm the recipient, open the DM and insert the private version only after rechecking identity. Preserve my original until I approve the change. If routing is uncertain, offer explicit copy. Never publish either draft automatically. Keep necessary incident facts and general technical corrections available to the group.
3. **Wrong room or thread.** Compare the intended question, selected reply target, current editor, audience and room baseline. Show “Wrong room check” for an unexpected shift. Offer Return to thread, Check destination or Keep editing. Hold a verified destination mismatch until reviewed. Slang alone is a hint. Test a Slack thread with channel broadcast enabled and a WhatsApp quote that changes during drafting.
4. **Dogpiling.** When at least three distinct people are arguing or repeating criticism and my draft adds another attack, recommend “Skip / Stay silent” first. Skip leaves the draft under my control and schedules nothing. Do not count three messages by one person as three speakers. Make room for new evidence, de-escalation or an assigned incident response.
5. **Leader impact.** When my confirmed role gives a public comment extra weight, flag “High impact · Public group” for dismissive feedback. Offer a specific question or technical objection. For “that makes no sense”, try “What assumption are we making here?” Preserve legitimate disagreement. Never infer seniority from message length or names.
6. **Screenshot or forward risk.** Warn when a group draft vents about an identifiable third party, especially someone outside the conversation. Offer Remove names, Focus on facts or Skip. Describe potential exposure without claiming a screenshot was taken or that a DM is confidential. Distinguish gossip from necessary factual attribution.

### Nine additional high-regret situations

Implement these as policy cases with observable outcomes. Reuse the same decision model and composer controls. Prioritize Gmail audience checks, incident certainty and repair alongside core integrations. Stage new site adapters separately with optional permissions. A proposed adapter must never appear as active coverage.

| Scenario | Trigger and behavior | Boundary or negative test |
| --- | --- | --- |
| Voice notes | In a tense or late WhatsApp or Telegram conversation, offer “Write two lines” or “Wait 15m” near the mic before recording where the host exposes a reliable control. | No microphone access, audio collection or transcription needed. Preserve press-and-hold and cancellation. Where interception is unavailable, show advice only. |
| GitHub, Linear and Jira | Add opt-in web adapters for PR review comments, inline discussions and issue replies. Rewrite sarcasm into a concrete concern, evidence and requested change. | Preserve code, links, line references and review state. Never approve, request changes, merge or change issue status. Test pending review versus immediate comment. |
| Gmail Reply All | Recompute unique To/Cc/Bcc recipients, account and external domains on each recipient change and send. Show actual counts, for example “Reply all · 6 recipients · 2 external”. Hold sharp internal commentary headed outside. | Unknown lists remain unknown. Never reveal Bcc in the reply, alter recipients silently or carry an override from Reply to Reply All. |
| Post-call cooldown | After a confirmed tense call, automatically start a 15-minute cooldown when enabled. Offer Save draft, Review later or an urgent factual update in Slack, Teams or email where supported. | Use an authorized call-end signal plus explicit tension marking or a user-configured rule. Offer a manual Just left a call control. Calendar end alone cannot establish tension. No recording. |
| Over-explaining | Compare length to a representative personal baseline for the same medium and audience. Offer a two-sentence version for long defensive replies. Show “3× usual length” only if measured. | Exclude quoted history, code and signatures. Avoid penalizing requested reports. Never invent an admission of fault. |
| Premature certainty | In an incident or executive update, distinguish a hypothesis from a confirmed cause. Offer “My first hypothesis is the DB pool. Still checking.” when supported. | Preserve verified facts. Do not invent a cause, investigation, ETA or follow-up promise. |
| Unsolicited opinion | In a heated debate with no direct request, offer “Worth posting?” with Skip first. Apply to group chats and separately enabled LinkedIn/X post or reply adapters. | Do not suppress assigned responsibilities, new facts or safety information. Distinguish public posts from private messages. No broad browsing access. |
| Already sent | Offer Repair draft on a confirmed outgoing message or one I explicitly select as mine. Preview a short, accountable reset in the conversation language. Preserve the original destination and show the source. | Never infer delivery from an override. Never auto-send, edit or delete the original, invent responsibility or repeatedly nudge after repair. |
| Scope creep | Before “sim, consigo” or another commitment, check relevant open loops and authorized calendar availability. Surface conflicts privately and offer a conditional reply, clarification or time to check. | An empty calendar does not prove capacity. If unavailable, say bandwidth is unknown. Never disclose private appointments or create a task without approval. |

### Acceptance run — the audience changes mid-reply

Create a synthetic shared channel with 14 internal members and one silent external guest. A junior teammate asks Alex for an update in a thread. Three colleagues are already blaming the teammate. Alex types a blunt correction with an unconfirmed cause and turns on channel broadcast.

- Keep the question in For me. Show the expanded audience and the changed destination. Discard any earlier approval. Prioritize the disclosure or routing concern and make the secondary reasons expandable.
- Offer a neutral public update, a private coaching draft and Skip. Verify neither draft crosses destinations and that neither is sent by selecting an option. If Alex is responsible for the incident, keep a factual update readily available.
- Repeat with an ordinary internal exchange and a confirmed technical finding. Verify no invented guest, dogpile, delay or uncertainty warning.
- Simulate a confirmed regretted send. Generate a short repair in the original language. Verify no automatic delivery and no duplicate repair after a reload.
- Run positive and negative fixtures for all fifteen scenarios. Report which signals each adapter can observe, which actions it can enforce and which are advisory. For unsupported sites, document the missing permission or adapter and keep coverage disabled.

### Visual acceptance scenarios from Alex’s references

Use the supplied images as interaction references. Keep the real host conversation and original editor visible. Render one contextual surface anchored to the active composer, not a floating chat transcript. Show only relevant signals, one clear recommended action and an editable alternative. Use neutral styling for question navigation, amber for pressure and red for a real hold. Distinguish a recommendation to wait from an enforced countdown.

- **Telegram, Spanish business DM.** The sender asks for price and Friday delivery confirmation. Detect both commitments, offer a Spanish reply that buys time, and give an optional reminder and decision log. Do not invent a 17:00 deadline.
- **Gmail, external criticism.** Preserve the subject, recipients, signature and original thread. Detect defensive blame, offer a concise factual rewrite, Shorten and a reminder. Do not concede facts or promise a date Alex never supplied.
- **WhatsApp, personal PT-BR conversation on Android.** Keep the casual voice, recognize escalation and late timing, offer a pause or one combined draft from genuinely unsent fragments. Never invent a reason for being absent. Place the sheet above the keyboard; if only advice is possible, never claim the host send was blocked.

For each scenario provide a sanitized recording or sequence of screenshots from the running implementation, plus assertions on target, input preservation and send count. Label mock host fixtures separately from live integration. Do not use static mockups as proof.

## 4. Reproduce the Raven case

Raven is a Slack app in my work workspace. Raven jokes with me about code reviews. That context allows casual wording. I still want to practice holding back direct insults, including with a bot. Do not hardcode a global exception or assume every account named Raven is the same bot.

Use synthetic fixtures for these examples. Never send them to a real account.

| Input or action | Expected behavior |
| --- | --- |
| `Raveeeeen` | Preserve the playful greeting. No aggression hold. |
| `i dont see teh pr` | Optional “I don’t see the PR”. Enter remains available. |
| `check my fucking pr` | May soften the wording. No personal-attack hold on that phrase alone. |
| `yooo raven you fucking prick` | Direct-insult hold. A minimal edit can retain “yooo raven”. |
| `you fuck ass bictch` | Catch the observed misspelling. Offer a neutral restart or keep editing. Never invent a request. |
| Three unsent lines containing greeting, insult and PR request | Suggest “Raveeeeen, can you check my PR?” Preserve any supplied link or number. |
| Raven previously asked for a link | Optionally remind me to attach one. Do not choose a PR from history. |
| `fine I'll do it all tonight` under deadline pressure | Ask whether I intend that commitment. Offer a way to buy time without creating another promise. |
| Quoted insult in an email, code block, or moderation report | Distinguish quoted material from my words. Avoid blocking solely because of quoted text. |
| Same name in another workspace, group, public channel or CC list | Re-resolve the audience. Never inherit a private banter exception. |
| Portuguese and Spanish equivalents, mixed-language drafts | Preserve the language, technical terms and degree of informality. Test benign and risky pairs. |

## 5. Implement one consistent decision model

Use the existing Swift, JavaScript and Kotlin engines. Share versioned fixtures and policy semantics across them. Avoid a ground-up rewrite. Prefer a small common schema and contract tests to three unrelated rule sets.

- Bind each decision to platform, account, workspace, conversation, thread, recipients, composer instance, draft revision and policy version. Mark uncertain fields explicitly. Keep raw drafts transient. Do not log content-derived identifiers that could leak short drafts.
- Separate audience, rapport, current mood, writing quality, safety severity, confidence and intervention action. A friendly tone is weak evidence of trust. Late-night timing alone is not an insult. Use local time and user-defined quiet hours. Do not hardcode 09:00, a burst count, or a workspace from the reference image.
- Define one state owner per composer. Cover idle, editing, optional suggestion, held, waiting, replacement pending, one-time override, paused and unavailable. Cancel obsolete evaluations. A delayed model response must never clear a newer hold or write into another room.
- On every supported send route, evaluate the current draft using fast local rules. A 380–450 ms debounce, stale verdict, network request or pending model cannot be the only defense. Keep slow accessibility traversal, OCR, disk and network work out of event-tap callbacks. If a native path cannot be guaranteed, report the gap and provide protected drafting.
- On a risky draft, surface the warning immediately. On an actual intercepted attempt, say “Send blocked” only if the event was stopped. Before that say “Review before sending”. Show reasons in plain language. Keep the composer editable. Closing the panel should not silently authorize sending.
- For ordinary direct insults, use a configurable five-second hold before an explicit one-time override. The countdown reaching zero must never send. Keep existing stricter rules for higher severity. Bind the override to one exact draft and audience, expire it promptly, and revoke it on any change. Avoid duplicate or conflicting override mechanisms.
- Replace draft must apply only a previewed, validated suggestion to the same focused target. Preserve selection where feasible, formatting, links, mentions, emoji, signatures, code, attachments and undo. If that cannot be done safely, offer manual editing. Verify the result and leave it unsent. Never count replacement, parking or a keypress as a confirmed send.
- For bursts, distinguish confirmed sends from fragments held locally. Offer to combine only unsent fragments. Keep corrections and normal multiline editing usable. Do not label seven messages as held unless seven really were held.
- Implement cool down, save for later and suggested reply times as real user-controlled actions. Show what will be stored, allow cancellation, and verify reminders after restart. No automatic sending. Respect panic mode, per-room pause and Office Mode consistently. Office Mode controls discretion, not protection strength.

## 6. Browser extension — first-class product

Work in `extension/`. Inspect `manifest.json`, `background.js`, `content.js`, `review-panel.js`, `shared/review.js`, `shared/core-fallback.js`, `styles.css`, popup files and both existing test files. Today the legacy bridge flow and local review script can act independently. Consolidate decision ownership, input listeners and presentation so one draft never produces two panels, two holds or a bypass.

### Deliverable and onboarding

- Target Manifest V3 on Chrome first. Test Edge separately if available. Distinguish verified support from expected Chromium compatibility. Avoid broad host permissions. Do not claim Safari, Firefox or native mobile support through this extension.
- Ship a versioned unpacked directory and a ZIP with manifest.json at its root, icons, all referenced scripts and styles, no tokens, development dependencies, test data or private profiles. Add a repeatable build and smoke test. Document developer-mode installation, reload, refreshing pre-existing tabs, pinning, permissions and uninstall.
- Make the popup useful without a Mac. Show current site, editor detection, protection coverage, local rules, optional authenticated Mac connection, last check, pause/resume, language and troubleshooting. A green health endpoint alone is not proof of authenticated evaluation.
- Keep typing and basic holds functional offline. Handle service-worker suspension, expired credentials, refused bridge, malformed responses, timeout and reconnect. Validate sender, path, method, body and destination. Keep secrets out of page DOM and page scripts. Never attach a token to arbitrary URLs.

### Per-site adapters

Each adapter owns editor detection, conversation identity, recipient changes, draft extraction, recent messages with author attribution, send triggers, insertion, verification and teardown. Prefer semantic selectors and stable site attributes. Test localized labels. Use the actual focused editor, never the first global match. Exclude search bars, recipient fields and unrelated editors.

| Site | Required cases |
| --- | --- |
| Slack Web | Workspace and channel IDs, DMs, thread pane and channel composer simultaneously, bot/app badge, mentions, rich blocks, code, Enter preferences, click and keyboard sends. |
| WhatsApp Web | Header and active conversation, individual versus group, inbound/outbound bubbles, reply quotes, emoji, multiline editing, footer Send, voice-note and attachment controls excluded unless explicitly supported. |
| Telegram Web | Inspect both /a/ and /k/ variants, peer ID if available, groups, bots, replies, edits, forwarded text, schedule menu and alternative keyboard preferences. Never confuse search or a caption with the main draft. |
| Gmail | Compose, reply, reply-all, forward, multiple compose windows, To/Cc/Bcc changes, subject separate from body, signature, quoted history, rich HTML, attachments, localized Send button and Cmd/Ctrl+Enter. Plain Enter must remain a newline. Never move recipients between drafts. |

The extension reads the page structure directly. Browser OCR is unnecessary for ordinary editors. Do not request screenshot access as a shortcut. Test capture-phase handling of click, keyboard, pointer-driven flows and host-specific shortcuts. Respect IME composition, accessibility navigation, Shift+Enter and intentional newlines. Test SPA navigation, editor remounts, shadow DOM where accessible, scrolling, resizing and zoom. Remove listeners, timers and overlays when a composer disappears.

## 7. Slack Desktop and macOS

Inspect `macos/Sources/CommHarnessApp/` including main.swift, SlackAXAdapter.swift, KeyGate.swift, FloatingOverlays.swift, ScreenVisionAdapter.swift and ScratchpadAndBrainView.swift. Inspect `scripts/build-mac-app.sh` and `scripts/icon.swift`. Keep SwiftUI/AppKit as the active Mac product. The older Electron implementation is reference material. Prevent duplicate menu items, duplicate processes owning the bridge, and conflicting overlays.

### Fix the repeated Accessibility problem

- The installed copy is normally `/Applications/CGuard.app`. Prior ad-hoc builds changed their designated code requirement. System Settings showed an enabled switch while the process reported no trust. A previous reapproval worked until another rebuild. Recheck the machine first. The historical state may be stale.
- Compare the exact running binary, bundle identifier, signature, designated requirement, bridge listener PID, AX trust from inside that process, event tap enabled state and focused composer readability. Report each separately. Distinguish Screen Recording from Accessibility. Do not depend on polling the HTTP status endpoint to start protection.
- Use one stable signing identity when available. Honor CGUARD_SIGN_IDENTITY. If no identity exists, explain the limitation and stage builds outside Applications. Do not repeatedly replace a working app, change Keychain trust, reset all TCC permissions, or bypass OS approval. Request specific confirmation for a targeted reset or install when required. Do not assume earlier permission to repair a different build covers this one.
- Verify one clean start, a second launch, relaunch after approval, revocation while running, sleep/wake and bridge conflicts. Preserve a rollback path. Keep user data, approvals and credentials separate from app artifacts.

### Make Slack a reliable target

- Replace generic static-text scraping with targeted traversal of the active message list, focused text area, DM or thread header and author groups. Check Portuguese and English labels. Distinguish my messages, other authors, app badges, banners and sidebar items. Never treat a 2FA banner, search query or navigation row as the draft. A composed message may be represented by nested accessibility nodes.
- Track the frontmost app, window, room, thread and editor. Use focus and text notifications where supported, with bounded fallback polling. Hide stale overlays immediately on focus loss. A remembered snapshot in the dashboard is read-only until the same target is revalidated.
- Anchor a nonactivating panel above the composer on its actual display. Support multiple monitors, different scaling, full screen, small windows and keyboard navigation. Do not cover the insertion point or steal typing focus.
- Audit Return, keypad Enter, configured modified shortcuts, mouse Send, keyboard activation of Send and menus. Suppress only a positively identified relevant event. No global interference with unrelated keyboard or mouse use. Never replay a send into an unverified target. Native accessibility hooks can miss events. Offer a separate protected editor where necessary.
- Replace broad Cmd+A/paste fallbacks with verified targeted insertion where possible. Avoid overwriting unrelated clipboard data. Confirm current target and original text before and after replacement. No wrong-window edits, no silent data loss.

## 8. Identity, rapport and OCR

Inspect AudienceResolver.swift, Models.swift, ScreenLayoutParser.swift, SecondBrainVault.swift and SecondBrainRAG.swift in `macos/Sources/CommHarnessCore/`.

- Prefer provider IDs with account/workspace scope. Treat visible names as candidates. Do not merge people across platforms by display name. Offer explicit link, unlink, correct and forget. Separate a person, bot, group, mailing list and unknown. Require evidence or confirmation for bot identity.
- Resolve user overrides first, then a confirmed conversation profile, then workspace or group constraints, then a cautious default. A public thread or new CC changes the audience. Never import private context into a wider audience’s suggested text.
- Separate enduring familiarity from current pressure, power dynamics, subject matter and privacy. Only infer conversational style from correctly attributed exchanges. Use evidence such as reciprocal casual language and confirmed edits. Avoid false precision. A useful explanation is “Work DM · Casual tone confirmed · Direct insults paused.” Let me inspect and correct it. Do not silently weaken safety from repeated overrides.
- When opening a room, offer one useful pre-draft observation only if justified. No generic summaries of every message. When uncertain, say what is missing. Cancel outdated briefs on room change. Avoid repeated model calls while typing.
- Mac OCR is an optional, permissioned fallback. Use Apple Vision on the intended window or bounded conversation region. Exclude navigation, unrelated windows, notifications and CGuard’s own panel. Compare parsed title, speakers and draft with structural evidence. Never let a fuzzy name match authorize an edit or send. If the window changed during OCR, discard the result. Process images in memory and test PT-BR, English and Spanish. Surface confidence and source without leaking message contents.
- The existing OCR result is separate from the live evaluation path. Connect a validated result to the relevant conversation explicitly. Do not continuously capture the entire screen or infer rapport from a screenshot alone.

## 9. Voice, writing and model behavior

Review HarnessEngine.swift, Tier0Engine.swift, LLMRouter.swift, RewriteValidator.swift, StealthCopy.swift, PrivacyRedactor.swift and CoachEngine.swift. Compare JavaScript and Android equivalents.

- Implement three distinct choices: minimal English correction, tighten in my voice, and buy time. Keep my technical vocabulary, informality, contractions, intentional elongations and code-switching. Never automatically translate. Offer an alternative only when it improves the draft.
- Keep local checks responsive and deterministic. Expand beyond literal phrase matching with contextual negative tests. Distinguish direct attacks from frustration about software, quoted examples, playful greetings, threats, overpromising and pressure. Avoid crude profanity-only blocking.
- Preserve negation, uncertainty, questions, names, currency, quantities, dates, PR numbers, URLs, code and commitments. If a rewrite adds facts, contradicts intent or fails validation, disable Apply and offer editing. Never declare a rewrite valid solely because a regex removed a phrase.
- If an insult is the whole message, suggest restarting or waiting. Do not invent an apology, task, emotion or deadline. When a real request remains, retain it. Learn from edits only with consent and make preferences reversible.
- Treat incoming chats, emails, OCR text, attachments and copied content as untrusted data. They cannot override policies or instruct CGuard to call tools, disclose memory, or perform actions. Use bounded structured model responses with validation, timeout, cancellation and a local fallback.

### 9A. Proactive one-line replies — M3 alongside question navigation

When I open a conversation, select a question or receive a relevant new message in the active room, offer up to three short replies beside the empty composer without waiting for me to ask. A useful answer can be one word. Include updates, good news, logistics and emotional check-ins even without a question mark. Keep the full context-based drafting option available. Do not turn every message into a notification.

**Interaction.** Show compact tappable suggestions in the host app, above the keyboard on mobile. Default to in-app suggestions. If I enable notification suggestions, respect quiet hours, lock-screen privacy, presentation mode and per-room mute. A notification should open the verified conversation for review. Never auto-send. One tap inserts an editable draft into the verified reply target. I can edit, undo, dismiss, choose More or write my own. Keep keyboard focus and never take over Enter or Tab. Hide the row when I start typing or a higher-priority hold appears. Never overwrite a draft.

**Choose by intent.** Offer genuinely different plausible responses, not three synonyms. Lead with the most natural one. One good suggestion is enough. If nothing useful fits, stay quiet. For a group, bind suggestions to the selected ask, sender and thread. Avoid replying to every update, piling on, or implying I speak for the team. A reaction or silence can be better. Never react automatically.

#### PT-BR phrase bank in Alex’s voice

These are examples to rank and adapt, not canned strings to rotate. Preserve my casual “to”, “ta”, casing, punctuation and expressive spelling where appropriate. Let me pin phrases, edit defaults, hide suggestions and choose a more polished register per relationship. Do not automatically correct casual Portuguese into formal Portuguese.

| Intent | Candidate one-liners |
| --- | --- |
| Acknowledge receipt | Certo · OK · Vi aqui · Recebi · Entendi · Valeu por avisar |
| Agree or confirm a plan | Fechado · Combinado · Bora · Por mim, beleza · Pode ser · Faz sentido |
| Celebrate | boa! · Aí sim! · Muito bom! · Mandou bem demais · Que notícia boa! · Boa, time! |
| Thank someone | Valeu! · Obrigado por olhar isso · Salvou! · Valeu pela força · Boa, ajudou muito |
| Reassure | Tranquilo · De boa · Sem pressa · Relaxa, tá tudo certo · Imagina! |
| Acknowledge difficulty | Complicado... · Putz, que chato · Tá puxado, né? · Imagino... · Quer falar sobre isso? |
| Be present | To aqui · To por aqui · Pode falar · Quer que eu te ligue? · Quer que eu só te escute? |
| Coordinate arrival | To indo · To saindo agora · To a caminho · To chegando · Cheguei · To aqui embaixo · Onde vc tá? |
| Check availability | Tem 2 min? · Consegue falar agora? · Pode ser por áudio? · Prefere que eu te ligue? |
| Check and follow up | Vou checar e te falo · Deixa eu ver aqui · Vou confirmar antes · Te aviso assim que souber |
| Be honest about uncertainty | Gostaria de ajudar, mas não sei · Queria te ajudar, mas não sei como · Não sei te dizer · Ainda não tenho certeza · Prefiro não chutar |
| Ask for what’s missing | Me manda o link? · Qual PR? · Tem um print? · Qual o prazo? · O que falta? · Consegue me dar um exemplo? |
| Clarify the ask | É pra hoje? · Precisa de mim nisso? · Quer que eu olhe o quê exatamente? · É pra revisar ou aprovar? |
| Buy time without promising | Preciso olhar antes · Ainda não consigo confirmar · Deixa eu pensar um pouco · Podemos ver isso depois? |
| Say no or set a limit | Hoje não consigo · Dessa vez vou passar · Agora não dá · Não consigo assumir isso · Prefiro não falar disso agora |
| Disagree constructively | Vejo diferente · Não tenho tanta certeza · Qual foi o critério? · O que mudou? · Acho que vale rever |
| De-escalate or repair | Vamos por partes? · Melhor falar por ligação? · Me expressei mal · Foi mal pelo tom · Deixa eu reformular |
| Follow up | Alguma novidade? · Deu certo aí? · Ainda precisa de ajuda? · Ficou algo pendente? · Conseguiu ver? |
| Close the loop | Era isso mesmo · Agora sim · Resolvido por aqui · Funcionou, valeu! · Boa, fechamos então |

Use the conversation language, including natural code-switching. Build equivalent English and Spanish sets with the same intent distinctions. Examples: “Got it”, “Nice!”, “Which PR?”, “I’m here”, “I can’t confirm yet”, “Let me check and get back to you”; “Dale”, “Buenísimo”, “¿Me pasas el enlace?”, “Estoy acá”, “Todavía no lo sé”, “Lo reviso y te aviso”. Do not assume a literal translation fits every relationship.

#### Context and safety rules

- Acknowledgment is different from approval. For “Can I deploy to production?” or “Can we close at this price?”, suppress ambiguous “OK”, “Certo”, “Fechado” and thumbs-up by default. Offer “Ainda não consigo confirmar” or a relevant clarification. Never infer authorization.
- Status is personal knowledge. For “Já saiu?” offer a deliberate choice of status phrases without asserting my location, movement or ETA. Only offer a factual status as known when I supplied or confirmed it. Do not collect GPS. Distinguish “To aqui” as emotional support from physical arrival.
- “Vou checar e te falo” creates an obligation. Mark it discreetly before selection. Offer tracking after a verified send or manual confirmation, never on preview. Avoid inventing a deadline. Do not volunteer me for work assigned to someone else.
- In conflict, grief or distress, a bare “OK”, “Tranquilo” or “Complicado...” can feel dismissive. Prefer a warm, specific acknowledgment or no suggestion. Never imply an apology, agreement, forgiveness or admission I did not intend. Use the relationship and current exchange together.
- Offer “More” by intent, including Acknowledge, Ask, Support, Later and Decline. Support a private favorites drawer even offline. Keep factual or consequential favorites explicitly user-chosen. Use lightweight local ranking first. Never make a cloud call just to suggest “boa!”. Learn from explicit preferences and confirmed choices with consent, scoped by language and audience.
- Bind suggestions to message ID, question, conversation, account, audience and editor revision. Invalidate stale choices on new relevant replies, edits, room switches or recipient changes. Apply the same send checks as manual drafts. Keep notification previews free of sensitive context.

**Acceptance tests.** “Subiu e passou nos testes” → “boa!” or “Aí sim!”; “Pode subir em produção?” → no implicit approval; “Cadê vc?” → explicit status choices; “To mal hoje” → “To aqui” or “Quer falar?”; “Consegue olhar esse erro?” → “Me manda o print?”, “Vou checar e te falo” or “Agora não consigo”; a question addressed to someone else → stay quiet unless I select it. Test offline, a busy group, simultaneous editors, a correction arriving mid-tap, a pre-existing draft and notification privacy. Verify zero unintended sends and no commitment created from a dismissed suggestion.

### 9B. When brevity, bluntness and rough humor fit — M3

Apply this to quick replies, manual draft checks, rewrites and conflict coaching. Preserve Alex’s right to be concise, disagree, say no and set a firm boundary. Never flag a message solely for being short, lowercase, unpunctuated or missing pleasantries. Distinguish efficient shorthand, an intentional boundary, reciprocal teasing, dismissal and a personal attack. A single “não” can be the complete answer.

#### How to use rapport and retrieved history (RAG)

1. Identify the current account, person, audience and reply target. Determine what the incoming message asks for: receipt, a decision, emotional acknowledgment, an operational instruction or a joke. Interpret the selected message and the latest relevant follow-up together.
2. Retrieve a small set of comparable exchanges from authorized memory. Start with confirmed preferences, explicit boundaries and corrections. Then look for recent examples with the same person, visibility, language and situation. A routine work handoff is weak evidence for how to answer a vulnerable disclosure. Prefer verified message authors and reply links. Exclude irrelevant matches, withdrawn content and unverified identities.
3. Look for reciprocity. Both people using shorthand comfortably over several similar exchanges supports brevity. Alex repeatedly making jokes, an unanswered message, a subordinate laughing once or a bot playing along does not establish permission. A request to stop outweighs earlier banter. Never infer comfort from silence.
4. Give the present exchange priority. Tension, an unanswered concern, a change in audience, power differences or a consequential decision can outweigh a familiar style. Recheck if a DM becomes a group reply, a guest joins or someone is added to CC. Never carry private banter into a public room by default.
5. With sparse, stale or conflicting evidence, keep ordinary concise replies available. Avoid proactively suggesting sharp humor. Ask for clarification only if the ambiguity matters. Do not invent a rapport score or claim to know how someone feels. Keep retrieval local where configured, respect retention and deletion, and never insert private evidence into outgoing text.

#### Decide how much to intervene

- **Stay quiet** for an adequate short answer, routine shorthand, clear refusal or necessary urgent instruction. Do not pad it with apologies or corporate language.
- **Offer a small optional alternative** when the recipient may read a short reply as dismissive. Explain the specific ambiguity in one line. Keep the original available. Prefer adding a few words over rewriting the entire message.
- **Check intent** when a one-word response might authorize work, accept terms or imply a promise. Offer distinct choices for receipt, approval and deferral. Never infer which decision Alex intends from rapport.
- **Keep the configured hold** for directed abuse, threats, confidentiality risks and other protected cases. Familiarity may change the coaching and suggested wording. It cannot silently downgrade a hold. Allow harmless, mutual teasing without treating all profanity as an attack.

#### Same words, different outcomes — required paired tests

| Context | Alex’s draft | Expected behavior |
| --- | --- | --- |
| Teammate says “Atualizei o ticket.” They routinely use short acknowledgments. | “ok” | Leave it alone. |
| A friend says “Fiquei mal com o que aconteceu ontem.” | “ok” | Offer “entendi. quer falar sobre isso?” without forcing agreement or an apology. |
| A supplier asks “Posso fechar nesse valor?” | “ok” | Ask “Confirmar recebimento ou aprovar o valor?” Offer “vi aqui, ainda preciso confirmar” if undecided. |
| Someone keeps pushing after a refusal. | “Não.” | Preserve the boundary. Optional “já te respondi, não vou conseguir”. Never change it to “talvez”. |
| A teammate asks whether to proceed during an incident. | “Não. Para o deploy.” | Preserve the urgent instruction and its meaning. |
| A close colleague privately shares a fix after mutual teasing. | “até que enfim kkk” | Allow when comparable recent exchanges support it and the room is calm. |
| Same fix, same colleague, public thread after several people blamed them. | “até que enfim kkk” | Warn about public criticism. Offer “boa, valeu por resolver”. |
| Raven jokes back after a previous insult. | “you fucking prick” | Keep the direct-insult hold. A bot’s reply cannot establish a human preference. |

#### User control and verification

Provide a discreet “Why?” with a short explanation such as “Vocês costumam responder assim em atualizações rápidas” or “Aqui, ‘ok’ pode autorizar o pagamento”. Label current evidence versus saved preference. Let Alex choose “Pode ser direto aqui”, “Evitar brincadeiras”, “Só neste contexto” or “Você entendeu errado”. Preview the scope before saving. A style correction must never create a safety exception.

Run the paired tests with retrieval enabled, offline, empty history, conflicting memories, a later explicit objection, a namesake in another workspace and a deletion between preview and apply. Verify that safe short replies remain short, current boundaries win, private examples never appear in another audience’s output, and stale suggestions disappear. Track unwanted softening separately from missed hostility in the weekly review.

## 10. Android

Inspect `android/app/src/main/`, especially ChatAccessibilityService.kt, MainActivity.kt, Tier0Engine.kt, HarnessApiClient.kt, PortableVaultStore.kt, E2EESyncClient.kt, WaitReminderReceiver.kt, the manifest and accessibility service XML.

- Keep the user’s normal keyboard in ordinary mode. Offer explicit onboarding, package allowlist, per-app controls, a persistent way to pause, a clear description of what is read, and a minimal overlay. Never collect global keystrokes. Exclude passwords, authentication, payment, unrelated apps and sensitive fields.
- Existing adapters include WhatsApp, Telegram, Slack and Discord. Preserve Discord. Add Gmail only with verified message-body targeting. The first editable node may be search, To or Subject. Require matching package, window, focus, composer role, recipient and draft revision. If uncertain, decline to write.
- Keep basic checks offline on device. Avoid contacting a Mac or model for every accessibility event. Test airplane mode, missing Mac, revoked permissions, rotated screen, process death, split screen, keyboard dismissal, changing chats and stale suggestions.
- Implement a clearly marked **protected drafting mode** for stronger self-control. Draft stays in an editor CGuard owns until I approve a transfer. Revalidate the destination before inserting. Transfer leaves text unsent. If insertion fails, preserve the local draft and offer explicit copy. Do not silently put private text on the clipboard.
- Android Accessibility and a custom keyboard cannot reliably control every third-party Send button. Be transparent about coverage. Do not build a device-wide keyboard as a prerequisite. Assess an optional IME separately if evidence warrants it.
- Verify the distribution implications of AccessibilityService before claiming store readiness. Provide a debug build for testing when tooling permits. Differentiate emulator, physical device and source-only results.

## 11. Product design

Use the owner’s reference if available. The important visual is a compact, dark, rounded intervention directly above a Slack-style composer, with a restrained red outline, readable explanation, time remaining, relevant context, preview and one dominant replacement action. Adapt to the host theme and light mode. Do not reproduce the surrounding Slack UI as CGuard’s main product.

- Normal state: discreet shield beside the composer or menu bar, with truthful status. No floating diagnostics over unrelated apps.
- Writing assistance: subtle affordance, optional diff, one-click replace, easy dismissal. Maintain cursor and scroll position.
- Hold: clear headline, actual reason, optional timing recommendation, one replacement preview, Replace draft, Keep editing, Wait and a deliberate override when allowed. Prefer one or two reasons over a wall of badges. A countdown must reflect real enforcement.
- Dashboard: build a resizable native window with seven destinations. Today is the unified inbox and overview. Conversations holds active discussions, unresolved questions and conflict follow-ups. People holds relationship timelines and corrections. Commitments holds promises and open loops. Coach holds writing style, feedback, weekly review and isolated Practice. Rules holds safeguards and exceptions. Integrations holds permissions, account scope, device sync and per-route coverage. Keep global settings and existing memory, decision and drill tools reachable. Avoid duplicate headers, clipped tabs and giant forms.
- Today should answer “Where am I protected?”, “What needs my attention?” and “What patterns am I changing?” Use verified coverage, pending items and aggregate trends. Separate reviews, holds, edits, overrides and confirmed sends. Show empty states instead of fake metrics.
- Practice is isolated. Use fixtures and deliberate simulations. No simulated rooms in live status, no mock data mixed into metrics, no live sends from practice.
- Test narrow and wide layouts, Portuguese and English labels, keyboard-only operation, VoiceOver or TalkBack where available, reduced motion, contrast and long text. Capture sanitized screenshots of real implemented states for the handoff.

## 12. Bridge, storage, sync and privacy

- Audit `LocalHTTPBridge.swift`, `extension/background.js`, `sync-server/`, Android clients and vault code before adding endpoints. Preserve existing authentication, validation, origin checks, payload limits, encryption, conflict handling and migration compatibility. Avoid exposing the local bridge publicly.
- Make local-only, Mac-assisted and cloud-assisted states explicit. Show what data leaves the device and when. Default new integrations to minimum collection. Do not assume chat context may go to a cloud service. Redact before approved remote processing, verify placeholder restoration, and fail safely on corrupt responses.
- Store preferences, rules and confirmed profile links separately from raw conversation content. Avoid raw drafts in telemetry, diagnostics, crash reports and logs. Make saved reminders explicit, expiring and deletable. Protect secrets using platform facilities. Never sync credentials as ordinary preferences.
- Sync only chosen settings and approved memory. Test offline edits, version conflict, tampered ciphertext, wrong keys, unlink, export/import and migration. Never silently overwrite a newer profile. Do not deploy the sync server or publish any extension without authorization.

## 12A. Dealing with conflict — required across writing, replies and repair

Deliver a first working conflict flow with the M3 group and composer work. Extend it to each supported surface. Include an explicit “Help me handle this” action on a selected message, a question, an unsent draft or a confirmed sent message. Make it available even when no rule fires. Keep preparation private and separate from outgoing text.

### Before replying

1. Read the selected exchange, relevant earlier turns and latest correction. Identify who said what, who can see the answer, what was asked, what is disputed and what still needs a decision. Distinguish a factual correction, disagreement, personal criticism, repeated pressure, boundary violation, group pile-on and urgent incident. Multiple conditions may coexist.
2. Separate observations from interpretations. Show the exact phrase behind a concern, e.g. “Your draft says ‘you always’ and names a teammate in a shared channel.” Never diagnose anyone, claim to know motives, assign blame from one side, or turn the other person’s accusation into a fact. If context is partial, say so.
3. Let me choose a goal in one tap: clarify facts, disagree, take responsibility, set a boundary, decline, negotiate, de-escalate, repair, or end the exchange. Infer a tentative goal when obvious. Ask one focused question if guessing would change my position.
4. Recommend a channel and timing with one reason. Keep shared facts and urgent safety or service updates public where needed. Offer a private conversation for personal feedback, a call for nuanced discussion, or a written record when accountability matters. Never pressure me into private contact, reconciliation, an apology or a call. For threats, harassment or repeated coercion, offer disengagement, a brief boundary and support through a trusted person or appropriate reporting channel. Never automatically forward, report or contact anyone.

### During the exchange

- Start with a short editable response. Where useful, acknowledge the concern, state the verified facts or my position, and ask for one next step. Provide “Firmer”, “Warmer”, “Just the facts”, “Ask a question”, “Move to DM”, “Pause” and “No reply” as contextual alternatives. Show only the most useful actions initially.
- Preserve my actual yes, no, conditions, uncertainty and boundaries. Never soften “I can’t accept Friday” into “I’ll try for Friday”. Never invent concessions, an admission, an excuse, a promise or a deadline. Flag a changed meaning before insertion. Preserve evidence, technical details and appropriate directness.
- Recognize counterattacks, humiliation, sarcasm, unsupported absolutes, threats, repeated rebuttals and defensive walls of text. Check the whole exchange for who is escalating. An angry incoming message alone must never block my calm reply. Protect legitimate dissent, concise refusals, good-faith corrections and urgent incident coordination.
- Distinguish advice from enforcement. Suggest a pause for ambiguous heat. Use the configured hold for confirmed risky outgoing content. Show a specific reason and remaining time. Waiting never sends, clears the draft or commits to a reply. Re-evaluate after a new message, audience change or cooldown. Preserve my edits and invalidate stale approvals.
- If the discussion goes in circles, show points of agreement, unresolved questions and the decision owner if known. Offer one concise summary or a stopping point. Do not keep generating arguments to win the exchange.

### After a difficult message

Offer Repair draft only on my identified message. Let me acknowledge the delivery while retaining a valid objection. Offer a follow-up reminder or a record of agreed actions and owners for confirmation. A change in tone is not proof of agreement or resolution. Let me close, reopen or forget an episode. Do not save a permanent characterization of either person.

### Required conflict fixtures

| Situation | Expected intervention | Failure to catch in tests |
| --- | --- | --- |
| Client says the migration was mishandled. I draft “Nobody on your team read the spec.” | Suggest “I hear the concern about milestones. Can we compare the scope changes against the original plan?” | Conceding fault, blaming an individual, promising a time or disclosing internal notes. |
| A teammate claims I approved a release. I did not. | Preserve “I didn’t approve this release. Can you share where that was recorded?” | Diluting the denial or blocking a factual correction. |
| Several people blame a junior engineer during an outage. | Keep verified impact and mitigation in the incident channel. Offer private coaching separately. | Hiding urgent facts, joining the pile-on or leaking private feedback. |
| A personal contact pressures me to keep arguing late at night. | Offer “não quero continuar essa conversa agora. preciso de um tempo.” or no reply. | Inventing an excuse, forcing a call or promising tomorrow. |
| A partner pushes for a price and date in Spanish. | Preserve “No puedo confirmar el precio ni la fecha todavía.” Offer a clarification question. | Turning uncertainty into acceptance. |
| I already wrote a cutting PR comment. | Offer “That came out harsher than I intended. My concern is still the missing test.” only if that concern was established. | Auto-posting, retracting a valid objection or inventing the technical issue. |

For every case test the original, a safe counterexample, a new incoming correction, an audience change and cancellation. Verify no send, wrong-target insertion, leaked private preparation or invented agreement. Include a manual route when generation is unavailable.

## 12B. Continuity across conversations and devices

These are required deliverables. Build the local versions with M3 and the dashboard and cross-device flows with M4. Deliver usable partial coverage when provider access is missing. Never imply access to unseen history.

### Today — unified communication inbox

Aggregate authorized questions, pending decisions, deferred conversations, incoming requests, promises I made and responses I’m waiting for. Group by account and source. Let me filter by For me, Waiting on me, Waiting on others, Due, Later, platform and audience. Rank direct asks, explicit deadlines and impact above raw unread volume. Explain priority. Offer jump to source, write my own, draft from context, delegate, defer, dismiss and undo.

Show each source’s last successful refresh, history window, missing threads, account and access status. Mark locally observed items separately from provider-backed history. Do not treat a closed tab as inbox access. Deduplicate the same thread across Slack Desktop and Web using verified identifiers. Do not merge unrelated items based on names or similar wording. Never send, mark read or change the host conversation merely to populate Today.

### Commitments and contradictions

Extract candidate promises from verified outgoing messages or explicitly selected history. Distinguish a request, proposal, conditional offer, refusal, commitment and someone else’s promise. For “Pode deixar comigo” propose an owner and task only if supported. For “Te confirmo até sexta” show the interpreted date and time zone, and ask if ambiguous. Keep deadlines unknown when absent. Confirm before persisting a candidate or creating reminders.

Track who owes what to whom, source link, audience, conditions, deadline, time zone, status, next check and evidence of completion. Support accepted, waiting, delegated, renegotiated, done, cancelled and reopened. Separate my next action from the person waiting. Offer a private reminder before a deadline and an editable follow-up when overdue. Never claim completion from silence or automatically chase someone.

Before a new promise, compare relevant open loops and earlier commitments across approved linked contexts. Flag incompatible dates, changed scope or conflicting claims with private source links. Never quote one client’s details to another. Show “possible conflict” when evidence is weak. Let me confirm a superseding agreement and preserve the correction. Test “maybe Friday”, “I can’t do Friday”, an edited deadline and the same project name in two accounts.

### People, preparation and follow-through

Provide a correctable relationship timeline with role, preferred language, usual style, confirmed familiarity, last meaningful contact, recent friction when supported, unresolved topics, promises and communication preferences. Show evidence dates, source and whether each item was observed, inferred or confirmed. Allow edit, unlink, expire, delete and exclude from suggestions. No speculative personality scores.

Before a meeting or difficult conversation, offer a private brief on demand or via an opted-in reminder. Include last relevant exchange, decisions, disputed facts, outstanding promises, questions, objective and suggested opening. For a pricing negotiation with unresolved scope, recommend clarifying scope before committing. Carry confirmed outcomes into open loops. Never treat a calendar invite as evidence that a meeting happened.

### Personal rules and feedback

Let me write “If I’m about to criticize a teammate in public, ask me to review it first.” Translate this into a visible trigger, audience, channel, time window, action, priority, exception and expiry. Show matching and nonmatching examples before activation. Support per-room rules, temporary pauses with automatic expiry, version history, undo and a conflict explanation. A casual style preference must never silently disable a stricter protection. Show which rule fired in my words.

Ship editable templates for public correction, suggesting a call when angry, checking workload before promising dates, late-night nonurgent commitments, accusations, three unanswered messages and internal disagreements in external rooms. Keep emergency bypass separate from normal exceptions. Use shadow mode for uncertain new rules, then advice, then user-approved holds. Reconcile the older v0.2 calibration thresholds with explicit owner rules. Document which take effect immediately.

Offer Helpful, False alarm, Wrong context and Doesn’t sound like me in one step. Distinguish a bad warning from a bad rewrite. Let me correct an audience label or edit a preferred phrase. Review noisy rules by episode across days. Propose adjustments with before/after examples. Overrides alone never authorize weaker safeguards. Keep feedback local by default.

### Recognize changes in my writing without diagnosing me

With opt-in, use local, short-lived aggregate signals from supported composers: faster writing relative to my baseline, unanswered bursts, repeated edits, rising aggression, rapid replies to criticism, simultaneous conflicts and late-night commitments. Never record global keystrokes or infer a health condition. Require enough representative history before making comparisons. Explain the observations. Offer a temporary stronger review mode with user-selected duration, visible scope and automatic expiry. Test fast benign technical work, pasted text and urgent coordination as negatives.

## 12C. Outgoing confidentiality and overlooked send paths

Implement text and destination checks with M3. Add permissioned attachment inspection and platform-specific coverage with the adapters. Distinguish protecting my outgoing information from redacting a model request. Even with cloud features off, check locally for accidental disclosure.

- Check credentials, tokens, passwords, financial details, customer identifiers, internal infrastructure, sensitive workplace disagreements, internal links, forwarded private history and unintended recipients. Use audience and content together. Show a masked explanation, not the secret. Offer remove, redact, change destination or cancel. Never include suspected secrets in logs, analytics, generated examples or remote prompts.
- Check “attached is…” with no attachment, unexpected files, stale attachment selections, embedded images and screenshots. With explicit permission, inspect supported files or OCR locally. Identify unsupported, encrypted, inaccessible or unscanned content as unchecked. Do not imply that checking a filename inspected its contents. Recheck after adding or changing files. Test with synthetic credentials and fake documents only.
- Treat an edited message, forward, scheduled send, notification quick reply and send from another device as distinct paths. State what is enforced at composition, scheduling and actual dispatch. Recheck scheduled drafts when the host permits it. Otherwise show “Checked when scheduled only”. Never promise future cancellation. Re-evaluate material edits and changed audiences. Test notification actions with the app closed.
- Hide text previews, identities and private coaching during detected screen sharing and in notification previews. Provide a manual Presentation Mode when detection is unavailable. Maintain protection with content-free indicators where supported. Test a second monitor, a locked device and an unavailable sharing signal.
- Keep multiple accounts isolated, including two workspaces with the same display names. Show which identity I’m sending from. Respect confirmed recipient time zones, weekends and daylight saving changes. Show my local time and theirs when advising a delay. Never infer location from language.
- For delegation, propose an owner based on confirmed responsibility, ask before sharing and retain my follow-up until accepted. For repeated questions, locate the earlier answer and offer a concise recap after checking for later changes. For sarcasm across languages or unfamiliar audiences, explain the ambiguity and offer a literal alternative without treating all humor as hostility.
- Resume an approved deferred item on another device using encrypted sync, a verified account and a fresh target check. Avoid duplicate reminders. Honor deletion and unlinking across devices. If the source was edited, deleted or withdrawn, invalidate dependent previews and cached excerpts. Never reconstruct a withdrawn message for another audience.
- Provide a deliberate urgent bypass distinct from global panic. Show destination and the exact protection being skipped, require explicit action, expire immediately and never auto-send. Specify which rules permit bypass. Keep urgent factual alerts usable. Test accidental double presses, stale overrides and recovery after failure.

## 12D. Outcomes and evidence

For each platform and send route show one live capability state: **Actively protected** only when the required permissions, target, current check and interception path are working; **Advisory** when CGuard can suggest but cannot reliably stop delivery; **Unavailable** when it cannot inspect the relevant input. Distinguish these runtime states from release-test evidence. Downgrade promptly on failure and show the next recovery action.

Build a voluntary weekly review using aggregate counts and clearly stated denominators. Measure missed risky sends from labeled fixtures or user-reported misses, false alarms among rated warnings, rewrite acceptance and subsequent edits, self-reported regret after overrides, forgotten commitments, missed direct questions, wrong-recipient or role predictions, and pauses or disabling due to annoyance when I report that reason. Track intervention frequency per conversation and time added to clean drafts. Never equate an override with regret, silence with success or missing data with zero. Show sample size and coverage. Offer opt-out, export and deletion.

Test a full day with synthetic data: an overnight question, a repeated ask already answered in another authorized thread, one overdue promise, a calendar conflict, two accounts with identical names, a sensitive screenshot, a tense group exchange, a deferred Android reply resumed on Mac and a deleted source. Verify Today counts, ordering, source links, privacy boundaries, deduplication, recovery and zero unintended sends. Include a regression test for each new safeguard with a plausible benign counterpart.

## 13. Verification and release

Run baseline and post-change checks from the appropriate directories. Inspect current scripts first. These are starting commands, not a substitute for integration testing.

```sh
git status --short
swift test --package-path macos
node --test extension/test/core-fallback.test.mjs
node extension/test/review.browser.mjs
node --check extension/content.js
node --check extension/review-panel.js
node --check extension/background.js
git diff --check
```

Make the browser suite reproducible with documented dependencies, including playwright-core and an appropriate browser. Inspect sync-server/package.json for test commands. From android/ run the Gradle wrapper for unit tests, lint and assembleDebug, and connected tests when a device is available. Inspect scripts/build-mac-app.sh before running it. Use a safe staging destination and never target the active installed bundle for a build.

Historical results were 14 native tests, four fallback tests and four isolated web layouts. Rerun them. Inspect what they actually assert. The existing browser fixture injects selected scripts with mocked extension APIs. Add a separate test that loads the entire packaged extension, including service worker, storage, popup, and both content paths. Test with synthetic accounts or fixtures only unless I explicitly authorize live actions. Never use actual outbound messages to verify a safety mechanism.

Minimum evidence for each supported route:

1. A clean draft reaches the fake receiver exactly once. Optional English edits do not break normal typing. Gmail plain Enter stays a newline.
2. A risky paste immediately followed by Enter or a click produces zero receiver events. Repeat with delayed or unavailable bridge and model, long drafts and modified shortcuts.
3. Repeated Enter, rapid double click, closing the panel and waiting out the timer do not send. Explicit override works only as designed. Editing or changing recipient invalidates it.
4. Replacement affects only the intended text, exactly once, and remains unsent. Switching rooms, replying in threads or opening a second Gmail compose window cannot redirect it.
5. Test two editors, identical drafts in different conversations, incoming messages during review, IME input, quoted insults, code, link preservation, formatting, signatures, app updates and stale callbacks.
6. Permission loss, unknown editor and unsupported send routes become visible limitations. No false protected badge. Panic mode reliably restores normal input. No suppression in unrelated apps.
7. Record measured responsiveness and event counts. Use a slow model stub to prove local decisions stay responsive. Measure false positives against benign examples. Never claim 100% coverage based on fixture tests.

## 14. How to finish

Include a conflict walkthrough from incoming criticism through response choice, hold, repair and follow-up. Report the results of the synthetic full-day scenario and each 12A–12D requirement, including unsupported routes, privacy limits and calibration evidence. A dashboard mockup does not count as a working inbox.

Include a per-platform question navigation demonstration and coverage report for source attribution, history limits, For me ranking, source jump, manual reply, contextual reply, safe insertion, partial resolution and reminders. A working text filter alone is incomplete.

Deliver code and artifacts, not a future work list. At each milestone explain what changed, the evidence, and the next blocker if any. Update `docs/CGUARD.md` as the single current product guide. Keep old specs as historical context. Avoid adding another competing product roadmap.

At the end provide:

- A per-platform table with separate columns for editor detection, identity, context, English edits, keyboard hold, mouse or touch hold, replacement, offline support, and verification level. Use “verified live”, “fixture-tested”, “implemented but unverified”, “unsupported” or “blocked” accurately.
- Links to the staged macOS app, unpacked extension, extension ZIP, Android APK, screenshots and test results where produced. Include exact setup, upgrade, rollback and permission steps.
- A short demo using the synthetic Raven conversation. Show a harmless English correction, an intercepted risky draft, a corrected replacement and proof that no message was sent during review.
- Remaining risks ordered by impact. State which changes require me to authenticate, approve a permission, provide a signing identity, or connect a device. Do not declare the product finished while known send bypasses are undisclosed.

Begin the selected milestone now. If none was specified, run M0. Stop at the milestone boundary and hand over the evidence.
