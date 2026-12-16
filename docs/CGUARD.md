# CGuard | How it works and what remains

**CGuard should help you say what you mean in your own voice and give you time to reconsider a message you might regret.** You stay in the app where you’re writing. The dashboard is for preferences, relationships, practice and reviewing patterns.

This guide distinguishes current behavior from the intended experience. The older specifications describe ambitions. They are not evidence that a send will be stopped.

## Stealth and verification

See the [functional and privacy audit](AUDITORIA_STEALTH.md) for verified behavior, open risks and release checks. Stealth hides details in CGuard. Your chat and drafts remain visible in the original app. It does not disable providers. Use the dashboard switch or Shift–Command–H on Mac, and the extension popup or Alt–Shift–H in a supported tab. Check each surface separately. Turn off Stealth in private to use Memory or the web question navigator.

## Testing the local preview

- In the Mac dashboard, check **Integrations**. Accessibility trust and a running keyboard monitor are separate checks. A last visible room can remain on Today when the dashboard has focus. It does not prove that Return, clicking Send or replacement works in that room.
- In **Memory**, choose the export format, account, work or personal scope, and your own identity. Supply a stable room ID for a single Slack JSON or WhatsApp TXT. Use **Preview export** to inspect examples attributed to you. Cancel if attribution looks wrong. Saving includes incoming messages. The archive and key are both local under `~/.local/share/cguard-history`. Anyone with access to both can read the archive.
- Use **List saved conversations** to find the exact conversation ID and audience, then enter a question and use **Find my examples**. Pin or exclude examples, or delete the conversation. These examples are for manual review. They do not automatically flow into live model requests.
- In the browser popup, edit names and handles. These aliases apply across sites and are hints, not verified account IDs. Keep Mac review off for local-only browser rules. Enabling it may transmit drafts through a paired Mac to its configured provider. If the provider is unavailable, only local rules apply.
- Focus an empty supported web composer. **Compose** offers starters. Questions use up to 60 loaded text elements, prioritized by apparent relevance. Check **Source** before using a reply. **Later** reorders the list. **Done** lasts while the same source node is loaded. Neither schedules a message. Verify the thread manually. A response goal replaces the entire editable draft only after you choose **Replace draft**.
- For a held native send, wait for review and explicitly send again if appropriate. An expired timer does not replay a key. Never test send interception with a message that would cause harm if delivered.

Run `swift test --package-path macos` from the repository root and `npm run verify` inside `extension`. The browser suites use controlled pages. Live application changes can still break selectors or Accessibility behavior. The Android keyboard only controls its own send paths.

## What happens with Raven?

Imagine opening your Slack DM with Raven in CDX Pay. Slack shows an APP badge. Raven has been joking with you and asking for a PR link. You type three lines in one unsent draft.

> Raveeeeen  
> you fuck ass bictch  
> check my fucking pr

**The intended experience** is a panel above the composer that says “Direct insult · Send paused” and offers this edit.

> Raveeeeen, can you check my PR?

The greeting stays. The personal attack goes. If Raven asked for a link, a separate hint could say “Add the PR link.” CGuard should never invent a PR number, pick a ticket, or commit you to a deadline.

**Replace draft** changes the text for you to review. You still send it. **Keep editing** leaves the original in place. A timed override should apply only to that exact draft and recipient. Changing either should invalidate it.

**What works today:** local rules recognize the example insult. The browser panel has a five-second hold before a one-time override. The Mac panel uses different controls. Neither version reliably produces the example rewrite from conversation history. Three messages already sent cannot be combined or prevented retroactively. Combining separate messages would require holding them locally before the first send.

## Three questions CGuard has to answer

| Question | Evidence to use | Current limitation |
| --- | --- | --- |
| Who will receive this? | App, account, workspace, conversation ID, thread, recipient list and app badge | Slack Desktop relies heavily on the window title. A name alone can match multiple people. Raven’s bot identity is not automatically established. |
| How do we normally talk? | Your saved preferences, roles, mutual tone over time and the current conversation | Saved audience rules exist. There is no reliable automatic rapport estimate. Some readers label every line as coming from the other person. |
| Should this send pause? | Exact current draft, audience, direct insults, message bursts, timing and pressure to commit | Coverage varies by app, send method and permission. A warning cannot guarantee a block. |

### How rapport should work

Treat familiarity, role and the current mood separately. A close colleague can be handling an incident. A friendly client can still interpret “I’ll ship it tonight” as a commitment. A bot can joke back without changing your rule against insults.

CGuard can already use a saved conversation profile, inherit workspace defaults or fall back to heuristics. Where participant names are available, group rules can become stricter. These are useful defaults. They do not establish that a person welcomes a particular tone.

The proposed next step is to show a short, correctable explanation such as **“Raven · Slack app · Work DM · Casual wording · Direct insults paused.”** Use an app identifier or user confirmation for bot status. Learn familiarity only from correctly attributed exchanges. When the evidence is weak, show “Unknown” and keep the safeguards. A private DM preference should never silently transfer to a public channel or email with additional recipients.

## How each app is read

| Surface | What CGuard reads today | What can intervene today |
| --- | --- | --- |
| Slack Desktop on macOS | Accessibility reads the frontmost window, focused text and a limited sample of visible text. | Native overlay, plain Return/Enter and recognized Slack Send buttons while a hold is active. Requires working Accessibility and keyboard monitoring. |
| Slack Web, WhatsApp Web, Telegram Web | The extension reads the editable field and selected page elements, including some recent messages. | Local insult check on supported keyboard and click paths. Optional Mac connection for deeper review. |
| Gmail in a browser | The local review script reads the message body and tries to exclude signatures and quoted replies. | Checks recognized Send clicks and Ctrl/Command+Enter. Plain Enter inserts a line break. Gmail has no full thread or relationship analysis yet. |
| Android native apps | The existing Accessibility service samples visible text from WhatsApp, Telegram, Slack and Discord. Gmail is outside its current app list. | Floating advice and draft insertion. It cannot guarantee a hold on another app’s Send button. |

### Where OCR fits

OCR means turning pixels into text. **The browser extension does not use OCR.** It reads the page structure that the browser already has. That lets it locate the editor and Send button without a screenshot. Changes to a site’s layout, language or editor can still break detection.

On Mac, **⌘⇧R** requests a separate screen read. With Screen Recording permission, Apple Vision reads a selected window locally in Portuguese, English or Spanish. A layout parser estimates the header, speakers, messages and draft. It matches visible names against saved profiles. A name appearing in a sidebar, quote or forwarded message can mislead it.

The Mac app currently stores that screen result separately from the live Slack draft check. Screen Recording permission alone cannot enable send interception. OCR cannot establish rapport, verify identity or stop a click.

## How to solve Slack Desktop

**Current known gap:** the last installed build reported Accessibility and keyboard monitoring off even though System Settings showed CGuard enabled. The app had been rebuilt with an ad-hoc signature. Each changed build can require new approval. Treat Slack Desktop as unprotected until verified.

1. **Keep the installed identity stable.** Reuse a signing certificate across releases. The build script supports a signing identity, but the last check found no valid certificate on this Mac. For the current build, re-register only the installed CGuard entry and verify the running process reports access.
2. **Read the actual conversation.** Locate Slack’s message list and focused composer. Separate your messages from others, DMs from threads, and app badges from ordinary text. Use OCR only when structured data is missing and the user has enabled it.
3. **Check the exact draft at send time.** The native watcher polls roughly every 450 milliseconds. A fast paste and send can outrun it. Recheck the room and draft before accepting an edit or allowing a send. Never apply a delayed rewrite to another field.
4. **Show honest status.** Distinguish permission missing, composer found, draft checked and send held. A connected badge alone does not prove protection. If the draft can't be read, say so.
5. **Verify every send route independently.** Test Return, the Send button, configured shortcuts, rapid paste, thread replies and switching conversations. Native monitoring can fail open. For stricter protection, keep the text in a CGuard-controlled editor until review is complete.

## Writing help versus a hold

| Example | Intended response |
| --- | --- |
| “i dont see teh pr” | Offer “I don’t see the PR” without interrupting send. |
| “check my fucking pr” | Offer a lighter version. Swearing about a task alone is different from attacking the recipient. |
| “you fucking prick” | Pause and offer an edit, including in a bot DM. |
| “fine, I’ll do it all tonight” after pressure | Ask whether you want to commit. Offer “Let me check what’s realistic and get back to you.” |

The extension currently makes a small set of local English corrections. Broader rewriting can use the configured Mac service and voice guide on supported paths. Reliable style matching across every app remains a goal. Preserve names, links, numbers, uncertainty and the language you chose. Never add commitments.

## Android direction

Keep the normal keyboard for everyday suggestions. For a stronger hold, use a protected editor that keeps the draft inside CGuard until you approve transferring it. A custom keyboard can help with typing, but the host app still owns its Send button. Before adding Gmail, identify the message body separately from search, To, Cc and Subject. Recheck the recipient and field before inserting anything.

## Privacy and verification

Local spelling and insult checks run in the browser. On the three supported chat sites, a configured bridge can also pass draft text and recent messages to the Mac, including for proactive room summaries. Depending on settings, model requests can leave the device. The Android helper can use a Mac or a configured provider. Local OCR alone is not a guarantee that all later processing stays local.

**Last verified (Milestones M0–M5 complete on synthetic fixtures):**
- **Packaged Chrome Extension (MV3) — Slack Web (`packaged-slack.e2e.mjs`):** **fixture-tested** (9/9 passed loading real built `extension/dist/unpacked/` in Chromium for Testing with service worker, storage, popup, and consolidated single-owner `review-panel.js`).
- **Packaged Chrome Extension (MV3) — 4 Surfaces (`m3-full-surfaces.e2e.mjs` + `review.browser.mjs`):** **fixture-tested** (4/4 surfaces passed: Slack Web Question Navigation + Mei correction + External Guest/Broadcast hold; Telegram Web Spanish decision pressure & buy-time; Gmail external criticism + preserved `.gmail_signature` + plain Enter newline + secret leak hold; WhatsApp Web PT-BR quick replies + insult hold).
- **Extension Unit, Policy, 9A/9B, Group, Conflict, Confidentiality & Opt-in Extra-Site Tests:** **12/12 passed** (`policy-v1.json`, `core-fallback.test.mjs`, `m3-modules.test.mjs`, `m5-extra-sites.test.mjs`; deterministic local review p95 < 50 ms).
- **Native macOS Swift Core & App (`swift test --package-path macos`):** **19/19 passed** (includes M1 4-format local history imports + encrypted AES-256-GCM store, M2 read-only Slack/Gmail connectors + audience verifier, M4 synthetic full-day inbox/contradictions/E2EE sync resume/weekly review, and Vision OCR tests).
- **Blind E2EE Sync Server (`sync-server/`):** **1/1 passed** (`node --test`).
- **Android Kotlin (`./gradlew testDebugUnitTest assembleDebug`):** **fixture/unit-tested + APK built** (`ProtectedDraftActivity.kt`, `WaitReminderReceiver.kt`, `PolicyAndCryptoTest.kt`, `android/app/build/outputs/apk/debug/app-debug.apk`).
- **Live macOS Slack Desktop Status (read-only diagnosis — `/Applications/CGuard.app` untouched):** **Unavailable / unprotected.** Running `/Applications/CGuard.app` (`com.commharness.cguard`, ad-hoc signed, `0 valid identities found` in Keychain) reports `accessibilityGranted: false`, `keyGateRunning: false`, `screenRecordingGranted: false` via `/v1/live/active`. New release build is staged separately at `macos/build/CGuard-staged.app`.

### Per-Platform Verification & Capability Matrix (Section 14)

| Platform | Editor detection | Identity | Context / Questions | English edits | Keyboard hold | Mouse / touch hold | Replacement | Offline support | Verification level |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **Slack Web (Chrome MV3)** | Scoped channel + thread pane (excludes search) | Workspace/channel URL + title + APP badge | Recent messages, Question Nav, Mei-style corrections | Optional, non-blocking | Sync capture Enter hold + 5s timer | Sync capture click/pointerdown on Send | Safe plain-text replace, leaves unsent | Full local rules + Wait reminders | **fixture-tested** (packaged MV3) |
| **WhatsApp Web (Chrome MV3)** | Footer textbox | Header title | Inbound/outbound bubbles + 9A quick replies | Optional, non-blocking | Sync capture Enter hold | Sync capture Send click | Safe replace, leaves unsent | Full local rules | **fixture-tested** (packaged MV3) |
| **Telegram Web (Chrome MV3)** | `/a/` & `/k/` composers | Peer title & hash | Recent bubbles + decision pressure | Optional, non-blocking | Sync capture Enter hold | Sync capture Send click | Safe replace, leaves unsent | Full local rules | **fixture-tested** (packaged MV3) |
| **Gmail (Chrome MV3)** | Compose/reply body (excludes `.gmail_signature`/quotes) | Recipient emails (To/Cc/Bcc) | External criticism + confidentiality scan | Optional, non-blocking | `Ctrl/Cmd+Enter` held; plain Enter = newline | Sync capture Send click | Preserves `.gmail_signature`, leaves unsent | Full local rules | **fixture-tested** (packaged MV3) |
| **GitHub / Linear / Jira / LinkedIn / X** | Opt-in only (`optional_host_permissions`, disabled by default) | Repo/PR/thread context | Code-review sarcasm & public post check | Optional rewrite preserving code/links/L-refs | Advisory | Advisory | Manual apply (never approves/merges) | Local rules | **fixture-tested** (unit only; opt-in) |
| **Slack Desktop (macOS native)** | Targeted AXTextArea (excludes search) | Window title + API connector (`ReadOnlySlackConnector`) | AX rows + optional Vision OCR (`⌘⇧R`) | Local + optional bridge | `KeyGate` event tap (requires AX trust) | AX Send button check | Verified `AXValue` replace | Full local Swift core | **blocked** live (no signing identity; AX trust false on installed build) |
| **Android (WhatsApp / Telegram / Slack / Discord)** | Accessibility node scan + CGuard-owned `ProtectedDraftActivity` | Room header / explicit user recipient | Recent visible lines + Tier 0 brief | Via Mac bridge or direct Gemini | **Advisory** in host apps; **Held** in Protected Drafting Mode | **Advisory** (cannot reliably block third-party Send) | `ACTION_SET_TEXT` or explicit share chooser (unsent) | Offline Tier 0 + local vault + AlarmManager reminders | **implemented but unverified** on physical device (unit + APK build passed) |

### Artifacts, Setup, Upgrade & Rollback

- **Packaged Chrome Extension (Unpacked):** `extension/dist/unpacked/`
- **Packaged Chrome Extension (ZIP, `manifest.json` at root, 17 runtime files, zero dev/test/secrets):** `extension/dist/cguard-extension-v0.2.0.zip`
- **Staged macOS App Bundle (active `/Applications/CGuard.app` preserved):** `macos/build/CGuard-staged.app`
- **Android Debug APK:** `android/app/build/outputs/apk/debug/app-debug.apk`
- **Sanitized Packaged E2E Screenshots:** `extension/dist/screenshots/` (`slack-web-held.png`, `slack-web-english-edit.png`, `m3-slack-questions.png`, `m3-telegram-spanish.png`, `m3-gmail-defensive.png`, `m3-whatsapp-held.png`)

**Chrome Extension Setup / Upgrade / Rollback:**
1. Open `chrome://extensions`, enable **Developer mode**, click **Load unpacked**, select `/Users/alex/Projects/comm-harness/extension/dist/unpacked`.
2. Pin **CGuard**, then **refresh all open** Slack, WhatsApp, Telegram, and Gmail tabs.
3. Upgrade: run `cd extension && node scripts/build-extension.mjs`, click **Reload** in `chrome://extensions`, refresh open tabs.
4. Rollback / Uninstall: click **Remove** in `chrome://extensions` (clears extension local storage).

**macOS Upgrade / Rollback (only when you choose to replace `/Applications/CGuard.app`):**
1. Obtain/configure a persistent signing identity (`export CGUARD_SIGN_IDENTITY="Apple Development: ..."`), then rebuild with `./scripts/build-mac-app.sh`.
2. Back up current app first: `cp -R "/Applications/CGuard.app" "/tmp/CGuard-backup.app"`.
3. Install staged app, then re-approve **only** CGuard in **System Settings → Privacy & Security → Accessibility** and verify `GET /v1/live/active` reports `accessibilityGranted: true` and `keyGateRunning: true`.
4. Rollback: stop `CommHarnessApp` and restore `/tmp/CGuard-backup.app` to `/Applications/CGuard.app`.

**Safe acceptance test:** use an isolated test account or local fixture. Confirm a harmless English edit stays optional, a risky draft pauses immediately, and Replace changes only the intended draft. Verify the receiving side gets nothing during a hold. Repeat after switching rooms, changing recipients, disabling permissions and disconnecting the Mac. Never use a real insult in a live conversation to find out whether a guard is working.

## Project references

- [Mac live watcher](../macos/Sources/CommHarnessApp/main.swift), [Slack reader](../macos/Sources/CommHarnessApp/SlackAXAdapter.swift) and [send controls](../macos/Sources/CommHarnessApp/KeyGate.swift)
- [Screen reader](../macos/Sources/CommHarnessApp/ScreenVisionAdapter.swift), [layout parser](../macos/Sources/CommHarnessCore/ScreenLayoutParser.swift) and [audience rules](../macos/Sources/CommHarnessCore/AudienceResolver.swift)
- [Browser review panel](../extension/review-panel.js), [chat adapters](../extension/content.js) and [browser tests](../extension/test/review.browser.mjs)
- [Android service](../android/app/src/main/java/com/commharness/service/ChatAccessibilityService.kt)
