# CGuard — Agent Review & Hardening Checklist

This checklist captures every real-world bug, bypass, and UX inconsistency observed during live Slack Desktop testing (and cross-platform builds), plus concrete verification criteria for reviewing/hardening agents.

**Related repositories:**
- Core harness (macOS app, Chrome MV3 extension, Android helper, E2EE sync server): `melocalex/comm-harness`
- Android IME fork (HeliBoard + CGuard pre-send gate): `melocalex/cguard-keyboard`

---

## P0 — Critical Live-Testing Issues (Slack Desktop macOS)

### 1. Paste (`Cmd+V`) & Electron Focus Drop-Outs
- **Observed bug:** Copying a hostile message and pasting it into Slack Desktop sometimes failed to open the popup or let the message send immediately via Return or clicking the green Send button.
- **What changed:**
  - `macos/Sources/CommHarnessApp/SlackAXAdapter.swift`: added `resolveComposerElement(from:)` walking up 3 AX parent levels so Electron/Quill focusing a nested `<p>` (`AXGroup`) or `AXStaticText` still resolves the outer `AXTextArea`.
  - `macos/Sources/CommHarnessApp/KeyGate.swift` + `main.swift`: added `Cmd+V` fast-path (`onPasteDetected`, 120ms re-eval), added `onSyncReturnCheck` on `leftMouseDown` over Slack's Send button, and added a 2-tick (400ms) grace window on transient `nil` AX snapshots.
- **What reviewing agents must check & improve:**
  1. **Verify `AXFocusedUIElement` across all Slack composer states:** main DM composer, thread reply pane, channel composer, and edit-existing-message box (especially after `Cmd+V`, `Cmd+Shift+V`, drag-and-drop, and right-click → Paste, which does NOT fire `Cmd+V`).
  2. **Right-click → Paste & menu Edit → Paste:** Currently only `Cmd+V` triggers the 120ms fast-path; menu/context-menu paste still relies on the 200ms poll + 450ms debounce. Consider firing fast evaluation whenever `abs(newDraft.count - oldDraft.count) >= 8` in a single poll tick (instant paste detection independent of shortcut!).
  3. **Verify Slack Send button hit-testing (`isSlackSendButton` in `KeyGate.swift`):** In Electron, clicking the paper-plane `<svg>` inside the Send button can return an `AXImage` or `AXGroup` child instead of the `AXButton` parent! Walk up 2 parent levels in `isSlackSendButton(_:)` so clicking the icon inside the Send button cannot bypass the gate.
  4. **Verify `readFocusedInputText` on multi-paragraph pastes:** Confirm whether Slack Quill populates `kAXValueAttribute` with only the first paragraph or the full text; if truncated, prefer recursive child collection when `AXTextArea` has multiple `<p>` (`AXGroup`) children.

### 2. Detection Reliability — Typos, Slang, Obfuscation & LLM Gate Latency
- **Observed bugs:**
  - Elongations (`"fuck uuu bitch"`), interrogative insults (`"are you retarded"`), and misspellings (`"retaraded"`, `"pedophile bullshit"`) slipped past regex-only Tier 0.
  - Waiting only for async polling meant hitting Enter fast beat Gemini.
- **What changed:**
  - Added `collapseElongations(_:)`, interrogative/standalone/fuzzy stems (`retar[a-z]{0,5}`, `pedophil[a-z]{0,4}`, `bullshit`, PT-BR & ES insults) across macOS Swift, Chrome JS, Android helper, and CGuard Keyboard.
  - Added **Gate-Until-AI-Cleared** (`DraftClearanceStore` + `onSyncReturnCheck` + `postVerifiedReturn()` tagged `0xC044`) so unverified drafts `>= 15` chars hold Return until Gemini clears or blocks them.
- **What reviewing agents must check & improve:**
  1. **Short-draft gap (`< 15` chars):** Short insults/hostility under 15 chars with typos (e.g. `"fuk u"`, `"u dum"`, `"vtnc"`, `"fdp"`, `"idi0t"`) skip the `>= 15` char LLM gate if not matched by Tier 0. Add leetspeak normalization (`0→o, 1→i, 3→e, 4→a, 5→s, @→a, $→s`) before Tier 0 regexes across ALL 4 platforms, and evaluate whether `>= 8` chars or any 2+ word unverified draft should require LLM clearance on Return.
  2. **LLM timeout / offline fail behavior:** Trace what happens in `KeyGate.onReturnIntercepted` if Gemini times out, rate-limits (429), or the laptop is offline. Right now confirm whether a failed LLM call fails open cleanly for benign text while NEVER failing open on Tier 0 C2/C3 hits, and verify `overlay.showStatus("CGuard · Checking draft…")` cannot get stuck forever if an exception/cancellation happens.
  3. **In-flight `onReturnIntercepted` race:** If the user hits Return twice quickly while Gemini is still evaluating the first Return, ensure a single-flight lock prevents duplicate `postVerifiedReturn()` calls (which would double-send or send an empty line).
  4. **Rewrite safety invariant:** Verify that when `Local` softened rewrite is shown before Gemini finishes (or when Gemini fails), it NEVER suggests a half-cleaned insult (like `"yooooo raven terrible review are you retarded"` seen in earlier testing). Add unit tests asserting `suggestedRewrite` is `nil` or passes `!isDirectInsult(rewrite)` for every C2/C3 test case.

### 3. Burst Control & False-Positive Tuning
- **Observed bug:** Rapid nonsense spam (`sdfsdfsd`, `fds`, `fsd`, `f`) bypassed burst hold because `isShortCorrection` previously exempted all 1–2 word messages.
- **What changed:** Only explicit `*`-prefixed corrections bypass burst hold; 3rd Return within 30s is held synchronously inside `KeyGate.swift` (and mirrored in extension + Android keyboard).
- **What reviewing agents must check & improve:**
  1. **Per-conversation burst scoping:** Right now `_recentReturnTimes` in `KeyGate.swift` is global and resets only on `roomChanged`. Verify switching threads inside the same Slack channel (where `windowTitle` doesn't change!) or rapid legitimate back-and-forth when the *other* person replied in between doesn't falsely trigger burst hold.
  2. **Chrome Extension burst parity:** Verify rapid Enter presses in Slack Web / WhatsApp Web / Telegram Web cannot slip past the 3rd-message burst hold when the editor clears and refocuses rapidly.

### 4. macOS Ad-Hoc Code Signing & Accessibility (TCC) Friction
- **Observed friction:** Without a Developer certificate, every rebuild changes the binary's `cdhash`, causing macOS Accessibility (`AXIsProcessTrusted()`) to return `false` even while the toggle looks ON in System Settings (forcing the user to `-` remove and `+` re-add `/Applications/CGuard.app`).
- **What reviewing agents must check & improve:**
  1. Support a stable local self-signed code-signing identity (`CGUARD_SIGN_IDENTITY`) via a documented one-time setup script (with explicit user consent, never silently mutating Keychain) so rebuilds keep the same designated requirement and stop breaking Accessibility.
  2. Detect the "toggle looks ON but `AXIsProcessTrusted()` is false after update" state in the Dashboard and display explicit `-` then `+` instructions instead of just "Enable Accessibility".

---

## P1 — Overlay UX, Copy & Interactive Stability

1. **Zero-flicker panel positioning & focus stealing:**
   - Verify `FloatingOverlays.swift` `NSPanel` (`nonactivatingPanel`) NEVER steals key focus from Slack when appearing, updating in-place, or counting down the 5s hold timer — otherwise typing edits while the card is visible drops keystrokes or makes `captureFocusedSnapshot()` return `nil`.
2. **2-step override (`Override…` → `Confirm send raw`):**
   - Verify the confirmation resets cleanly if the draft text changes, the user switches chats, or 8 seconds pass without sending.
   - Ensure clicking `Replace draft` immediately clears the hold state for the *replaced clean text* without re-triggering a false hold, while NEVER auto-sending.
3. **Wait / Park reminder UX:**
   - Confirm `Wait 15m` reliably delivers a local macOS `UNUserNotification` (or fallback alert if notifications aren't authorized), surfaces the parked item under **Today / Conversations**, and clearly labels *"Reminder only — never auto-sends"*.
4. **Chrome Extension (`extension/review-panel.js`) parity:**
   - Port the 2-step `Override… → Confirm send raw` confirmation and Gate-Until-AI-Cleared (when the local macOS bridge is reachable) to the packaged MV3 extension (`extension/review-panel.js` + `extension/shared/review.js`) and rebuild `extension/dist/`.
   - Audit `extension/review-panel.js` on real live Slack Web, WhatsApp Web, Telegram Web, and Gmail DOMs (beyond Playwright fixtures) to verify `composer` selectors, paste events (`paste` + `input`), and Send-button click interception.

---

## P2 — Android CGuard Keyboard (`melocalex/cguard-keyboard`)

1. **In-app Send button vs Keyboard Enter key:**
   - WhatsApp, Telegram, and Slack on Android often put their primary Send button inside the app UI (above the keyboard) while the keyboard key is a newline (`Enter`).
   - Current CGuard Keyboard intercepts keyboard `ENTER`/`SEND` AND updates the persistent Obsidian banner live while typing/pasting, so the user sees the red hold banner right above the keys before reaching for the in-app Send button.
   - **Improvement for next agent:** Add optional **clipboard-paste detection** inside `CGuardImeBridge.onUpdateSelection` (when text length jumps sharply) so pasting a hostile message immediately pops the Obsidian banner even without tapping a key.
2. **Optional Gemini / Mac-Bridge AI Rewrite inside CGuard Keyboard:**
   - Currently the keyboard runs 100% on-device Tier 0 (`<1ms`, zero network permissions required for core typing).
   - Add an opt-in setting (disabled by default, respects privacy/password exclusion) to call the user's configured Gemini endpoint or encrypted Mac bridge for natural voice-matched reformulations in EN / PT-BR / ES.
3. **Real-device QA (Samsung S22 Ultra / One UI):**
   - Test keyboard height/insets with Samsung gesture navigation bar + One UI predictive back.
   - Verify `CGuardKeyboardBannerView` respects light/dark keyboard themes, doesn't clip on narrow/landscape screens, and never shows on password/PIN/OTP/search/URL fields.
   - Fix the minor Kotlin compiler warning in `CGuardImeEngineTest.kt:27` (unnecessary `!!`) and verify full upstream HeliBoard test suite (`:app:testDebugUnitTest`).

---

## P3 — Architecture, Sync, Privacy & Automated Testing

1. **Unified Rule & Fixture Single Source of Truth:**
   - Right now Tier 0 patterns exist in 4 places:
     - `macos/Sources/CommHarnessCore/Tier0Engine.swift`
     - `extension/shared/review.js`
     - `android/app/src/main/java/com/commharness/core/Tier0Engine.kt`
     - `cguard-keyboard/.../cguard/CGuardImeEngine.kt`
   - **Improvement:** Generate or validate all 4 engines against one shared JSON test corpus (covering EN, PT-BR, ES insults, typos, leetspeak, elongations, secrets, bursts, `*correction`, and benign casual slang false-positive checks) in CI so rule drift never happens again.
2. **Real-world regression test suite:**
   - Add automated tests for every real bypass caught in live testing:
     - `"yooooo raven you prick ass bitch"`
     - `"yooooo raven terrible review are you retarded"`
     - `"fuck uuu bitch"`
     - `"Raven are you retaraded that PR you sent me was senseless i believe you must be better prepared this some sort of pedophile bullshit"`
     - Rapid burst `"sdfsdfsd"` / `"fds"` / `"fsd"`
     - Clean casual PT-BR/EN messages (`"bora almoçar?"`, `"lgtm, merging now"`, `"*actually PR #70"`) that MUST NOT false-positive.
3. **Swift 6 concurrency warnings & bridge hardening:**
   - Clean up the remaining `Sendable` warning on `DispatchWorkItem` in `macos/Sources/CommHarnessCore/LocalHTTPBridge.swift:78`.
   - Verify `sync-server/server.mjs` rate limiting, payload size caps, and E2EE round-trip with the Android helper & macOS app across sleep/wake reconnects.
4. **Never-violate invariants (verify in every PR):**
   - **NEVER auto-send** on Wait, countdown expiry, or Replace Draft.
   - **NEVER log or commit** API keys, bridge tokens, vault plaintext, or private user chat exports.
   - **NEVER read or intercept** password, PIN, OTP, or search fields.
