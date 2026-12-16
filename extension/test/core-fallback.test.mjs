import test from "node:test";
import assert from "node:assert/strict";
import fallback from "../shared/core-fallback.js";

test("detectPlatform recognizes telegram, slack, and whatsapp", () => {
  assert.equal(fallback.detectPlatform("web.telegram.org"), "telegram");
  assert.equal(fallback.detectPlatform("app.slack.com"), "slack");
  assert.equal(fallback.detectPlatform("web.whatsapp.com"), "whatsapp");
  assert.equal(fallback.detectPlatform("example.com"), "other");
});

test("offline burst buffer holds 3rd message and uses subtle stealth copy", () => {
  const now = 1_700_000_000_000;
  const res = fallback.evaluateOfflineFallback({
    draft: "another quick follow-up thought here",
    recentSentTimestamps: [now - 10_000, now - 4_000],
    kind: "dm",
    stealthMode: true,
    nowMs: now,
  });
  assert.equal(res.action, "hold_burst_newline");
  assert.equal(res.presentation.stealthMode, true);
  assert.equal(res.presentation.chipText, "combine · ⏎⏎");
  assert.equal(res.presentation.dotStyle, "neutral");
});

test("short *correction bypasses burst hold", () => {
  const now = 1_700_000_000_000;
  const res = fallback.evaluateOfflineFallback({
    draft: "*typo",
    recentSentTimestamps: [now - 10_000, now - 4_000],
    kind: "dm",
    stealthMode: true,
    nowMs: now,
  });
  assert.equal(res.action, "pass");
});

test("decision pressure offers wait option in Portuguese, English, and Spanish", () => {
  const pt = fallback.evaluateOfflineFallback({
    draft: "nao sei se consigo fechar hoje",
    windowMessages: [{ who: "them", text: "Preciso saber agora, fechamos agora?" }],
    stealthMode: true,
  });
  assert.equal(pt.action, "offer_wait_decision");
  assert.equal(pt.decisionSupport.detected, true);
  assert.equal(pt.presentation.chipText, "defer?");
  assert.match(pt.decisionSupport.waitReplyOption, /calma/i);

  const es = fallback.evaluateOfflineFallback({
    draft: "no se si puedo cerrar hoy",
    windowMessages: [{ who: "them", text: "Necesito saber ahora, cerramos hoy?" }],
    stealthMode: true,
  });
  assert.equal(es.action, "offer_wait_decision");
  assert.equal(es.decisionSupport.detected, true);
  assert.match(es.decisionSupport.waitReplyOption, /revisarlo con calma/i);
});
