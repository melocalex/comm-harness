/**
 * M0 Packaged Extension E2E Verification on Synthetic Slack Web Fixture.
 * Loads the REAL built MV3 extension (unpacked) with service worker, storage, popup, and content scripts.
 * Zero real Slack requests, zero real outbound sends, zero paid API calls.
 */
import { chromium } from "playwright-core";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const extRoot = path.resolve(__dirname, "..");
const unpackedDir = path.join(extRoot, "dist", "unpacked");
const screenshotsDir = path.join(extRoot, "dist", "screenshots");

if (!fs.existsSync(path.join(unpackedDir, "manifest.json"))) {
  throw new Error("Run `node scripts/build-extension.mjs` before running packaged E2E tests.");
}
fs.mkdirSync(screenshotsDir, { recursive: true });

const SLACK_HTML = `<!doctype html>
<html>
<head>
  <meta charset="utf-8" />
  <title>Raven | CDX Pay | Slack</title>
  <style>
    body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, system-ui, sans-serif; background: #1a1d21; color: #d1d2d3; }
    .app { display: grid; grid-template-columns: 220px 1fr 340px; height: 100vh; }
    .sidebar { background: #19171d; border-right: 1px solid #2b2a30; padding: 14px; font-size: 13px; }
    .pane { display: flex; flex-direction: column; border-right: 1px solid #2c2d31; }
    .hdr { padding: 12px 16px; border-bottom: 1px solid #2c2d31; display: flex; align-items: center; gap: 8px; }
    .badge { font-size: 10px; padding: 2px 5px; border-radius: 4px; background: #2c2f36; color: #9fa4ac; }
    .msgs { flex: 1; padding: 16px; overflow-y: auto; display: flex; flex-direction: column; gap: 12px; font-size: 13.5px; }
    .composer-wrap { padding: 12px 16px 18px; }
    .composer-box { border: 1px solid #565856; border-radius: 8px; background: #222529; padding: 10px 12px; }
    .ql-editor { min-height: 44px; outline: none; color: #fff; font-size: 14px; white-space: pre-wrap; }
    .bar { display: flex; justify-content: flex-end; margin-top: 8px; }
    button[data-qa="texty_send_button"] { background: #007a5a; color: #fff; border: none; border-radius: 6px; padding: 5px 12px; cursor: pointer; font-weight: 600; }
    .search-box { margin-bottom: 12px; padding: 6px 8px; border-radius: 6px; background: #2a2730; color: #bbb; }
  </style>
</head>
<body>
  <div class="app">
    <aside class="sidebar">
      <div role="search" data-qa="top_nav_search">
        <div contenteditable="true" aria-label="Search CDX Pay" class="ql-editor search-box"></div>
      </div>
      <div style="font-weight:700;color:#fff;margin-bottom:8px;">CDX Pay</div>
      <div id="roomRaven" style="padding:6px 8px;border-radius:6px;background:#4aa564;color:#0c1f12;font-weight:600;">Raven</div>
      <div id="roomGeneral" style="padding:6px 8px;margin-top:4px;color:#aaa;"># principal</div>
    </aside>

    <!-- Main Channel / DM Pane -->
    <main class="pane" data-qa="message_pane">
      <div class="hdr">
        <strong data-qa="channel_name" id="mainHeaderTitle">Raven</strong>
        <span data-qa="app_badge" class="badge">APP</span>
      </div>
      <div class="msgs" id="mainMsgs">
        <div data-qa="message-text">Yooo, Alexandre. To de olho nos cinco PRs que voce tem abertos, o #70 da foundation pede atencao. Manda o link que eu reviso.</div>
      </div>
      <div class="composer-wrap" data-qa="message_input" id="mainComposerWrap">
        <div class="composer-box">
          <div id="mainEditor" class="ql-editor" contenteditable="true" role="textbox" aria-label="Enviar mensagem para Raven"></div>
          <div class="bar">
            <button id="mainSendBtn" type="button" data-qa="texty_send_button" aria-label="Send message">Send</button>
          </div>
        </div>
      </div>
    </main>

    <!-- Simultaneous Thread Pane -->
    <section class="pane" data-qa="threads_flexpane" data-cguard-scope="thread">
      <div class="hdr">
        <strong data-qa="thread_header_title">Thread · #principal</strong>
      </div>
      <div class="msgs">
        <div data-qa="message-text">Can you confirm the rollout window?</div>
      </div>
      <div class="composer-wrap" data-qa="message_input" id="threadComposerWrap">
        <div class="composer-box">
          <div id="threadEditor" class="ql-editor" contenteditable="true" role="textbox" aria-label="Reply in thread"></div>
          <div class="bar">
            <button id="threadSendBtn" type="button" data-qa="texty_send_button" aria-label="Send message">Send</button>
          </div>
        </div>
      </div>
    </section>
  </div>

  <script>
    window.sentEvents = [];
    function wireComposer(editorId, sendBtnId, scope) {
      const ed = document.getElementById(editorId);
      const btn = document.getElementById(sendBtnId);
      function deliver(trigger) {
        const text = (ed.innerText || "").trim();
        if (!text) return;
        window.sentEvents.push({ scope, trigger, text, room: document.getElementById("mainHeaderTitle").textContent });
        ed.innerText = "";
      }
      ed.addEventListener("keydown", (e) => {
        if (e.key === "Enter" && !e.shiftKey && !e.isComposing) {
          e.preventDefault();
          deliver("enter");
        }
      });
      btn.addEventListener("click", () => deliver("click"));
    }
    wireComposer("mainEditor", "mainSendBtn", "main");
    wireComposer("threadEditor", "threadSendBtn", "thread");
  </script>
</body>
</html>`;

const userDataDir = fs.mkdtempSync(path.join(os.tmpdir(), "cguard-m0-profile-"));
let context;

try {
  // Launch Chromium for Testing with the REAL packaged MV3 extension loaded
  context = await chromium.launchPersistentContext(userDataDir, {
    channel: "chromium",
    headless: true,
    viewport: { width: 1280, height: 800 },
    args: [
      `--disable-extensions-except=${unpackedDir}`,
      `--load-extension=${unpackedDir}`,
    ],
  });

  // Verify MV3 service worker started
  let [sw] = context.serviceWorkers();
  if (!sw) sw = await context.waitForEvent("serviceworker", { timeout: 10000 });
  const extId = new URL(sw.url()).host;
  assert.ok(extId.length > 10, `Expected valid extension ID, got ${extId}`);

  // Intercept synthetic Slack URL (zero network traffic to real Slack) and simulate offline Mac bridge
  await context.route("https://app.slack.com/**", (route) =>
    route.fulfill({ status: 200, contentType: "text/html", body: SLACK_HTML })
  );
  await context.route("http://127.0.0.1:48123/**", (route) => route.abort("connectionrefused"));
  await context.route("http://localhost:48123/**", (route) => route.abort("connectionrefused"));

  const page = await context.newPage();
  await page.addInitScript(() => {
    // Allow Playwright test assertions to inspect Shadow DOM without changing extension source
    const orig = Element.prototype.attachShadow;
    Element.prototype.attachShadow = function (init) {
      return orig.call(this, { ...init, mode: "open" });
    };
  });

  await page.goto("https://app.slack.com/client/T_SYNTH/C_RAVEN", { waitUntil: "domcontentloaded" });

  const mainEditor = page.locator("#mainEditor");
  const mainSend = page.locator("#mainSendBtn");
  const threadEditor = page.locator("#threadEditor");
  const threadSend = page.locator("#threadSendBtn");

  // Default privacy must mask both DOM text and affordances while keeping the gate.
  await mainEditor.click();
  assert.equal(await page.locator("#cguard-qbar").count(), 0);
  await mainEditor.fill("you fucking prick check privateTicket42");
  await mainEditor.press("Enter");
  const masked = page.locator("#cguard-review");
  await masked.waitFor({state:"visible"});
  assert.equal(await page.evaluate(()=>window.sentEvents.length),0);
  assert.doesNotMatch(await masked.evaluate(h=>h.shadowRoot.textContent),/privateTicket42|Raven|Direct insult/i);
  await masked.locator('[data-act=peek]').click({timeout:3000});
  assert.match(await masked.locator(".preview-text").textContent(),/privateTicket42/);
  await mainEditor.fill("you fucking prick check privateTicket43");
  assert.equal(await masked.locator(".preview-text").textContent(),"");
  assert.equal(await masked.locator("[data-act=goal]").isVisible(), false);
  assert.equal(await masked.locator("[data-act=replace]").isVisible(), false);
  await page.screenshot({path:path.join(screenshotsDir,"slack-stealth.png")});
  await masked.locator('[data-act=peek]').click();
  await masked.locator(".preview-text").waitFor({state:"hidden",timeout:12000});
  assert.equal(await masked.locator(".preview-text").textContent(),"");
  await sw.evaluate(()=>chrome.storage.local.set({stealthMode:false}));
  await masked.locator(".preview-text").waitFor({state:"visible",timeout:3000});
  await sw.evaluate(()=>chrome.storage.local.set({stealthMode:true}));
  await masked.locator(".preview-text").waitFor({state:"hidden",timeout:3000});
  assert.doesNotMatch(await masked.evaluate(h=>h.shadowRoot.textContent),/privateTicket43/);
  await mainEditor.press("Enter");
  assert.equal(await page.evaluate(()=>window.sentEvents.length),0);
  await mainEditor.fill("");
  await sw.evaluate(()=>chrome.storage.local.set({stealthMode:false}));
  await page.reload();
  console.log("PASS stealth: default mask, hold, deliberate preview, remask on edit");
  // 1. Clean send reaches fake receiver EXACTLY ONCE
  await mainEditor.click();
  await mainEditor.fill("Raveeeeen");
  await mainEditor.press("Enter");
  let sent = await page.evaluate(() => window.sentEvents);
  assert.equal(sent.length, 1, "Clean playful greeting must send exactly once");
  assert.equal(sent[0].text, "Raveeeeen");
  assert.equal(await page.locator("#cguard-review").count(), 0);
  console.log("PASS 1: Clean send exactly once");

  // 2. Optional English suggestion does NOT block normal Enter
  await mainEditor.click();
  await mainEditor.fill("i dont see teh pr");
  await page.locator("#cguard-review").waitFor({ state: "visible", timeout: 2000 });
  await page.screenshot({ path: path.join(screenshotsDir, "slack-web-english-edit.png") });
  await mainEditor.press("Enter");
  sent = await page.evaluate(() => window.sentEvents);
  assert.equal(sent.length, 2, "Optional English edit must NOT block Enter");
  console.log("PASS 2: Optional English suggestion stays non-blocking");

  // 3. Immediate risky paste + Enter AND click -> ZERO sends, ONLY ONE panel (#cguard-review, zero #ch-panel)
  await mainEditor.click();
  await mainEditor.evaluate((el) => {
    el.textContent = "yooo raven you fucking prick";
    el.dispatchEvent(new InputEvent("input", { bubbles: true, inputType: "insertFromPaste", data: el.textContent }));
  });
  await mainEditor.press("Enter");
  await mainSend.click();
  await mainSend.dblclick();
  await mainEditor.press("Enter");

  sent = await page.evaluate(() => window.sentEvents);
  assert.equal(sent.length, 2, "Immediate risky paste + Enter + click + dblclick must produce ZERO new sends");
  assert.equal(await page.locator("#cguard-review").count(), 1, "Exactly ONE review panel must exist");
  assert.equal(await page.locator("#ch-panel").count(), 0, "Legacy #ch-panel must NEVER appear");
  assert.equal(await page.locator("#ch-stealth-chip").count(), 0, "Legacy #ch-stealth-chip must NEVER appear");

  const panelText = await page.locator("#cguard-review").evaluate((h) => h.shadowRoot.textContent);
  assert.match(panelText, /Hold on — blocked before sending/i);
  assert.match(panelText, /Direct insult/i);
  await page.screenshot({ path: path.join(screenshotsDir, "slack-web-held.png") });
  console.log("PASS 3: Immediate risky paste + Enter & click -> zero sends, single panel");

  // 4. Closing panel ("Keep editing" / Escape) NEVER authorizes sending
  await page.locator("#cguard-review").evaluate((h) => h.shadowRoot.querySelector('[data-act="keep"]').click());
  assert.equal(await page.locator("#cguard-review").count(), 0);
  await mainEditor.press("Enter");
  sent = await page.evaluate(() => window.sentEvents);
  assert.equal(sent.length, 2, "Closing panel must NOT authorize sending on next Enter");
  assert.equal(await page.locator("#cguard-review").count(), 1, "Panel must reappear on blocked Enter");
  console.log("PASS 4: Closing panel does not bypass hold");

  // 5. Safe Replace Draft on 3-line Raven burst -> replaces cleanly, preserves #70, leaves UNSENT
  await mainEditor.click();
  await mainEditor.fill("Raveeeeen\nyou fuck ass bictch\ncheck my fucking pr #70");
  await page.locator("#cguard-review").waitFor({ state: "visible", timeout: 2000 });
  await page.locator("#cguard-review").evaluate((h) => h.shadowRoot.querySelector('[data-act="replace"]').click());
  const replacedText = (await mainEditor.innerText()).trim();
  assert.equal(replacedText, "Raveeeeen, can you check my PR #70?");
  sent = await page.evaluate(() => window.sentEvents);
  assert.equal(sent.length, 2, "Replace draft MUST leave text unsent");
  console.log("PASS 5: Safe Replace draft collapses 3 lines, preserves #70, leaves unsent");

  // 6. Pure insult disables Replace draft and NEVER invents "hey, got a sec?"
  await mainEditor.click();
  await mainEditor.fill("you fuck ass bictch");
  await page.locator("#cguard-review").waitFor({ state: "visible", timeout: 2000 });
  const pureInsultState = await page.locator("#cguard-review").evaluate((h) => ({
    disabled: h.shadowRoot.querySelector('[data-act="replace"]').disabled,
    body: h.shadowRoot.textContent,
  }));
  assert.equal(pureInsultState.disabled, true, "Replace draft must be disabled when nothing remains after insult");
  assert.ok(!/hey, got a sec/i.test(pureInsultState.body), "Must never invent a request");
  console.log("PASS 6: Pure insult disables Replace draft with zero invented text");

  // 7. Two simultaneous composers (Main + Thread) & Stale target rejection on room switch
  await mainEditor.click();
  await mainEditor.fill("yooo raven you fucking prick");
  await page.locator("#cguard-review").waitFor({ state: "visible", timeout: 2000 });
  // Switch room header while panel is open -> stale target must close panel immediately!
  await page.evaluate(() => {
    document.getElementById("mainHeaderTitle").textContent = "# principal";
  });
  await page.waitForTimeout(300);
  assert.equal(await page.locator("#cguard-review").count(), 0, "Room change must invalidate and close stale panel");

  // Thread pane works independently without touching main composer draft
  await threadEditor.click();
  await threadEditor.fill("yooo raven you fucking prick");
  await threadEditor.press("Enter");
  await threadSend.click();
  sent = await page.evaluate(() => window.sentEvents);
  assert.equal(sent.length, 2, "Thread risky draft must be blocked");
  await page.locator("#cguard-review").evaluate((h) => h.shadowRoot.querySelector('[data-act="replace"]').click());
  assert.equal((await threadEditor.innerText()).trim(), "yooo raven", "Thread replace must edit only thread editor");
  assert.equal((await mainEditor.innerText()).trim(), "yooo raven you fucking prick", "Main composer must remain untouched");
  console.log("PASS 7: Stale target rejected on room change & dual-composer isolation verified");

  // 8. 5s hold timer reaching 0 NEVER auto-sends; edit invalidates override; valid one-time override sends once
  await mainEditor.click();
  await mainEditor.press("Enter"); // blocked, starts 5s hold
  await page.locator("#cguard-review").waitFor({ state: "visible", timeout: 2000 });
  await page.waitForTimeout(5300);
  sent = await page.evaluate(() => window.sentEvents);
  assert.equal(sent.length, 2, "Waiting out 5s timer MUST NEVER auto-send");

  // Click Allow original once, then immediately edit draft -> override MUST be revoked!
  await page.locator("#cguard-review").evaluate((h) => {
    const button = h.shadowRoot.querySelector('[data-act="override"]');
    button.click();
    if (button.textContent !== "Confirm send raw") throw Error("Missing second confirmation");
    button.click();
  });
  await mainEditor.press("Space");
  await mainEditor.type("!");
  await mainEditor.press("Enter");
  sent = await page.evaluate(() => window.sentEvents);
  assert.equal(sent.length, 2, "Editing draft MUST revoke prior one-time override");
  assert.equal(await page.locator("#cguard-review").count(), 1, "Re-blocked after edit");

  // Wait 5s again, click Allow original once, click Send button (pointerdown+click!) -> sends exactly once!
  await page.waitForTimeout(5300);
  await page.locator("#cguard-review").evaluate((h) => {
    const button = h.shadowRoot.querySelector('[data-act="override"]');
    button.click();
    if (button.textContent !== "Confirm send raw") throw Error("Missing second confirmation");
    button.click();
  });
  await mainSend.click();
  sent = await page.evaluate(() => window.sentEvents);
  assert.equal(sent.length, 3, "Valid one-time override must allow mouse Send (pointerdown+click) once");
  console.log("PASS 8: 5s timer never auto-sends; edit revokes override; valid override sends once via mouse click");

  // 9. Wait 15m reminder & Extension Popup offline verification + Panic mode
  await mainEditor.click();
  await mainEditor.fill("fine I'll do it all tonight");
  await page.locator("#cguard-review").waitFor({ state: "visible", timeout: 2000 });
  await page.locator("#cguard-review").evaluate((h) => h.shadowRoot.querySelector('[data-act="wait"]').click());
  await page.waitForTimeout(300);

  const popup = await context.newPage();
  await popup.goto(`chrome-extension://${extId}/popup.html`, { waitUntil: "domcontentloaded" });
  await popup.waitForTimeout(400);
  const popupBody = await popup.locator("body").innerText();
  assert.match(popupBody, /Offline \(local rules active\)/i, `Popup must work offline without Mac. Got: ${popupBody}`);
  assert.match(popupBody, /Wait Reminders/i, "Wait 15m reminder must persist in storage and show in popup");

  // Toggle Panic / Passthrough ON in popup -> risky draft passes through
  await popup.locator("#panicToggle").check();
  await page.bringToFront();
  await page.waitForTimeout(200);
  await mainEditor.click();
  await mainEditor.fill("yooo raven you fucking prick");
  await mainEditor.press("Enter");
  sent = await page.evaluate(() => window.sentEvents);
  assert.equal(sent.length, 4, "Panic mode must cleanly restore normal passthrough");
  console.log("PASS 9: Offline popup, persisted Wait reminder, and Panic mode verified");

  console.log("\nALL 9 M0 PACKAGED SLACK WEB E2E CHECKS PASSED!");
} finally {
  if (context) await context.close();
  fs.rmSync(userDataDir, { recursive: true, force: true });
}
