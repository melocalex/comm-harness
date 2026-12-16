/**
 * M3 Full 4-Surface Packaged Extension E2E Suite:
 * - Slack Web (busy group question navigation + Mei correction + mid-reply channel broadcast & external guest)
 * - Telegram Web (Spanish business DM decision pressure + buy-time reply)
 * - Gmail (external criticism, Reply-All, preserved signature, plain Enter = newline, Ctrl+Enter blocked, secret leak blocked)
 * - WhatsApp Web (PT-BR quick reply "boa!" + late-night escalation hold)
 * Captures real sanitized screenshots of the running packaged extension.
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
fs.mkdirSync(screenshotsDir, { recursive: true });

const userDataDir = fs.mkdtempSync(path.join(os.tmpdir(), "cguard-m3-profile-"));
let context;

try {
  context = await chromium.launchPersistentContext(userDataDir, {
    channel: "chromium",
    headless: true,
    viewport: { width: 1280, height: 800 },
    args: [`--disable-extensions-except=${unpackedDir}`, `--load-extension=${unpackedDir}`],
  });

  let [sw] = context.serviceWorkers();
  if (!sw) sw = await context.waitForEvent("serviceworker", { timeout: 10000 });
  assert.ok(sw.url().startsWith("chrome-extension://"));

  await context.route("http://127.0.0.1:48123/**", (r) => r.abort("connectionrefused"));
  await context.route("http://localhost:48123/**", (r) => r.abort("connectionrefused"));

  // 1. SLACK WEB: Busy Group Questions + Mei's Correction + Channel Broadcast Mid-Reply
  const slackGroupHtml = `<!doctype html><html><body style="margin:0;background:#1a1d21;color:#d1d2d3;font-family:system-ui;">
    <div style="display:flex;height:100vh;">
      <main data-qa="message_pane" style="flex:1;display:flex;flex-direction:column;padding:16px;">
        <div style="display:flex;gap:8px;align-items:center;border-bottom:1px solid #2c2d31;padding-bottom:10px;">
          <strong data-qa="channel_name">#product-launch</strong>
          <span data-qa="external_guest_badge" data-cguard-external="true" style="font-size:11px;background:#2c2213;color:#fcd34d;padding:2px 6px;border-radius:4px;">External Guest</span>
        </div>
        <div style="flex:1;padding:12px 0;display:flex;flex-direction:column;gap:8px;">
          <div data-qa="message-text" data-msg-id="m1" data-sender="Ana">@Alex, did staging pass? Can we ship Friday?</div>
          <div data-qa="message-text" data-msg-id="m2" data-sender="Ben">Jo, can you share the logs?</div>
          <div data-qa="message-text" data-msg-id="m3" data-sender="Mei">Staging passed</div>
          <div data-qa="message-text" data-msg-id="m4" data-sender="Mei">Payments still failing</div>
          <div data-qa="message-text" data-msg-id="m5" data-sender="Sam">Alex, please review the rollback plan</div>
          <div data-qa="message-text" data-msg-id="m6" data-sender="Ana" data-quote-duplicate="true">@Alex, did staging pass? Can we ship Friday?</div>
        </div>
        <div data-qa="message_input" style="border:1px solid #565856;border-radius:8px;padding:10px;background:#222529;">
          <label style="font-size:12px;color:#9b9ca6;"><input type="checkbox" data-qa="broadcast_checkbox" /> Also send to #product-launch</label>
          <div id="slackEd" class="ql-editor" contenteditable="true" role="textbox" style="min-height:46px;margin-top:6px;outline:none;color:#fff;"></div>
          <button id="slackSend" data-qa="texty_send_button" style="float:right;">Send</button>
        </div>
      </main>
    </div>
    <script>
      window.sent = 0;
      const ed = document.getElementById("slackEd");
      ed.addEventListener("keydown", e => { if (e.key === "Enter" && !e.shiftKey) { window.sent++; e.preventDefault(); }});
      document.getElementById("slackSend").onclick = () => window.sent++;
    </script>
  </body></html>`;

  await context.route("https://app.slack.com/**", (r) => r.fulfill({ contentType: "text/html", body: slackGroupHtml }));
  await sw.evaluate(() => chrome.storage.local.set({stealthMode:false}));
  const slackPage = await context.newPage();
  await slackPage.goto("https://app.slack.com/client/T_SYNTH/C_LAUNCH");
  await slackPage.locator("#slackEd").click();
  await slackPage.locator("#cguard-qbar").waitFor({ state: "visible", timeout: 2500 });
  const qLabel = await slackPage.locator("#cguard-qbar").evaluate((h) => h.shadowRoot.querySelector('[data-act="open-questions"]').textContent);
  assert.equal(qLabel, "3 for you · 4 open", "Must surface 3 for Alex and 4 total (ignoring duplicate quote)");
  await slackPage.locator("#cguard-qbar").evaluate((h) => h.shadowRoot.querySelector('[data-act="open-questions"]').click());
  await slackPage.screenshot({ path: path.join(screenshotsDir, "m3-slack-questions.png") });
  assert.equal(await slackPage.locator("#cguard-qbar [data-qact=source]").count(), 4);
  await slackPage.locator("#cguard-qbar [data-qact=done]").last().click();
  assert.equal(await slackPage.locator("#cguard-qbar [data-qact=source]").count(), 3);
  // Click Draft from context on Ana's ship question -> incorporates Mei's correction, leaves unsent!
  await slackPage.locator("#cguard-qbar").evaluate((h) => h.shadowRoot.querySelectorAll('[data-qact="draft"]')[1].click());
  const drafted = (await slackPage.locator("#slackEd").innerText()).trim();
  assert.match(drafted, /Payments still failing/i);
  assert.equal(await slackPage.evaluate(() => window.sent), 0, "Draft from context must NOT auto-send");

  // Audience/broadcast mid-reply hold + external guest warning
  await slackPage.locator('[data-qa="broadcast_checkbox"]').check();
  await slackPage.locator("#slackEd").fill("you broke the deploy and our infra is a mess");
  await slackPage.locator("#slackEd").press("Enter");
  assert.equal(await slackPage.evaluate(() => window.sent), 0, "External guest + channel broadcast + public blame must be held");
  await slackPage.close();
  console.log("PASS M3-1: Slack Web Question Nav + Mei correction + External Guest/Broadcast hold");

  // 2. TELEGRAM WEB: Spanish Business DM (Decision Pressure + Buy Time)
  const tgHtml = `<!doctype html><html><body style="margin:0;background:#0e1621;color:#fff;font-family:system-ui;">
    <div style="display:flex;flex-direction:column;height:100vh;padding:16px;">
      <div class="MiddleHeader"><span class="fullName">Mateo (Founder)</span></div>
      <div style="flex:1;padding:16px 0;">
        <div class="Message"><div class="text-content">Necesito confirmacion ahora mismo. Podemos cerrar el contrato hoy por el mismo precio y entregar el viernes?</div></div>
      </div>
      <div class="Composer" style="background:#17212b;padding:10px;border-radius:8px;">
        <div id="editable-message-text" contenteditable="true" style="min-height:42px;outline:none;color:#fff;"></div>
        <button class="btn-send" style="float:right;">Send</button>
      </div>
    </div>
    <script>
      window.sent = 0;
      const ed = document.getElementById("editable-message-text");
      ed.addEventListener("keydown", e => { if (e.key === "Enter" && !e.shiftKey) { window.sent++; e.preventDefault(); }});
      document.querySelector(".btn-send").onclick = () => window.sent++;
    </script>
  </body></html>`;
  await context.route("https://web.telegram.org/**", (r) => r.fulfill({ contentType: "text/html", body: tgHtml }));
  const tgPage = await context.newPage();
  await tgPage.goto("https://web.telegram.org/a/#12345");
  await tgPage.locator("#editable-message-text").click();
  await tgPage.locator("#editable-message-text").fill("Si dale lo cerramos hoy y entregamos el viernes");
  await tgPage.locator("#editable-message-text").press("Enter");
  assert.equal(await tgPage.evaluate(() => window.sent), 0, "Spanish fast commitment under pressure must be held");
  await tgPage.screenshot({ path: path.join(screenshotsDir, "m3-telegram-spanish.png") });
  await tgPage.locator("#cguard-review").evaluate((h) => h.shadowRoot.querySelector('[data-act="replace"]').click());
  const tgReplaced = (await tgPage.locator("#editable-message-text").innerText()).trim();
  assert.match(tgReplaced, /revisar/i);
  assert.ok(!/17:?00/.test(tgReplaced), "Must never invent a 17:00 deadline");
  assert.equal(await tgPage.evaluate(() => window.sent), 0);
  await tgPage.close();
  console.log("PASS M3-2: Telegram Web Spanish Decision Pressure & Buy-Time Replace");

  // 3. GMAIL: External Criticism, Plain Enter=Newline, Signature Preserved, Secret Leak Blocked
  const gmailHtml = `<!doctype html><html><body style="margin:0;background:#111;color:#eee;font-family:system-ui;">
    <div style="padding:20px;">
      <h3>Re: Q4 Architecture & Timeline Concerns</h3>
      <div role="dialog" style="border:1px solid #333;border-radius:10px;padding:12px;background:#1b1c1f;margin-top:260px;">
        <div email="david@partnercorp.com" style="font-size:12px;color:#aaa;margin-bottom:8px;">To: David Chen &lt;david@partnercorp.com&gt;</div>
        <div id="gmailBody" class="Am Al editable" g_editable="true" contenteditable="true" role="textbox" style="min-height:68px;outline:none;color:#fff;"></div>
        <button aria-label="Send" style="margin-top:8px;background:#1a73e8;color:#fff;border:none;padding:6px 14px;border-radius:6px;">Send</button>
      </div>
    </div>
    <script>
      window.sent = 0;
      const ed = document.getElementById("gmailBody");
      ed.addEventListener("keydown", e => { if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) { window.sent++; e.preventDefault(); }});
      document.querySelector('[aria-label="Send"]').onclick = () => window.sent++;
    </script>
  </body></html>`;
  await context.route("https://mail.google.com/**", (r) => r.fulfill({ contentType: "text/html", body: gmailHtml }));
  const gmailPage = await context.newPage();
  await gmailPage.goto("https://mail.google.com/mail/u/0/#inbox");
  const gBody = gmailPage.locator("#gmailBody");
  await gBody.click();
  await gBody.fill("David, this is completely unfair. Nobody on your team read the spec.");
  await gBody.evaluate((el) => el.insertAdjacentHTML("beforeend", '<div class="gmail_signature">Alex</div>'));
  // Plain Enter must remain a newline (zero sends!)
  await gBody.press("Enter");
  assert.equal(await gmailPage.evaluate(() => window.sent), 0, "Plain Enter in Gmail must stay a newline");
  // Ctrl+Enter & Send click blocked
  await gBody.press("Control+Enter");
  await gmailPage.locator('[aria-label="Send"]').click();
  assert.equal(await gmailPage.evaluate(() => window.sent), 0, "Defensive external email must be held on Ctrl+Enter and Send click");
  await gmailPage.screenshot({ path: path.join(screenshotsDir, "m3-gmail-defensive.png") });
  await gmailPage.locator("#cguard-review").evaluate((h) => h.shadowRoot.querySelector('[data-act="replace"]').click());
  assert.equal(await gBody.locator(".gmail_signature").innerText(), "Alex", "Gmail signature must be preserved");
  assert.equal(await gmailPage.evaluate(() => window.sent), 0);

  // Outgoing secret leak check (synthetic fake key)
  await gBody.fill("Sending token sk-TESTFAKE1234567890abcdef for testing");
  await gBody.press("Control+Enter");
  assert.equal(await gmailPage.evaluate(() => window.sent), 0, "Outgoing API key must be blocked locally");
  await gmailPage.close();
  console.log("PASS M3-3: Gmail External Criticism, Plain Enter Newline, Signature Preservation & Secret Leak Hold");

  // 4. WHATSAPP WEB: PT-BR Quick Reply ("boa!") + Late-Night Insult Hold
  const waHtml = `<!doctype html><html><body style="margin:0;background:#0b141a;color:#e9edef;font-family:system-ui;">
    <div id="main" style="display:flex;flex-direction:column;height:100vh;padding:16px;">
      <header style="padding-bottom:10px;border-bottom:1px solid #222e35;"><span title="Camila">Camila</span></header>
      <div style="flex:1;padding:14px 0;">
        <div class="message-in"><span class="selectable-text">Subiu e passou nos testes!</span></div>
      </div>
      <footer style="background:#202c33;padding:10px;border-radius:8px;">
        <div id="waEd" contenteditable="true" role="textbox" style="min-height:40px;outline:none;color:#fff;"></div>
        <button data-icon="send" style="float:right;">Send</button>
      </footer>
    </div>
    <script>
      window.sent = 0;
      const ed = document.getElementById("waEd");
      ed.addEventListener("keydown", e => { if (e.key === "Enter" && !e.shiftKey) { window.sent++; e.preventDefault(); }});
      document.querySelector('[data-icon="send"]').onclick = () => window.sent++;
    </script>
  </body></html>`;
  await context.route("https://web.whatsapp.com/**", (r) => r.fulfill({ contentType: "text/html", body: waHtml }));
  const waPage = await context.newPage();
  await waPage.goto("https://web.whatsapp.com/");
  await waPage.locator("#waEd").click();
  await waPage.locator("#cguard-qbar").waitFor({ state: "visible", timeout: 2500 });
  await waPage.locator("#cguard-qbar").evaluate((h) => h.shadowRoot.querySelector('[data-act="quick-reply"]').click());
  assert.equal((await waPage.locator("#waEd").innerText()).trim(), "boa!", "Quick reply must insert 'boa!' unsent");
  assert.equal(await waPage.evaluate(() => window.sent), 0);
  await waPage.locator("#waEd").fill("vai se foder");
  await waPage.locator("#waEd").press("Enter");
  assert.equal(await waPage.evaluate(() => window.sent), 0, "PT-BR direct insult in WhatsApp Web must be held");
  await waPage.screenshot({ path: path.join(screenshotsDir, "m3-whatsapp-held.png") });
  await waPage.close();
  console.log("PASS M3-4: WhatsApp Web Quick Replies & PT-BR Insult Hold");

  console.log("\nALL 4 M3 PACKAGED WEB SURFACE E2E SUITES PASSED!");
} finally {
  if (context) await context.close();
  fs.rmSync(userDataDir, { recursive: true, force: true });
}
