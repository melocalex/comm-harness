import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { performance } from "node:perf_hooks";
import reviewMod from "../shared/review.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const fixturePath = path.join(__dirname, "fixtures", "policy-v1.json");
const fixture = JSON.parse(fs.readFileSync(fixturePath, "utf8"));

test("policy-v1.json versioned fixtures pass all Raven, trilingual, quote, and commitment cases", () => {
  assert.equal(fixture.schemaVersion, 1);
  for (const tc of fixture.cases) {
    const res = reviewMod.review(tc.draft, {
      windowMessages: tc.windowMessages || [],
      nowHour: typeof tc.nowHour === "number" ? tc.nowHour : 14,
      recentSentCount: tc.recentSentCount || 0,
    });

    if (tc.expected.action === "pass") {
      assert.equal(res, null, `[${tc.id}] expected pass (null), got ${JSON.stringify(res)}`);
      continue;
    }

    assert.ok(res, `[${tc.id}] expected decision object, got null`);
    if (typeof tc.expected.risky === "boolean") {
      assert.equal(res.risky, tc.expected.risky, `[${tc.id}] risky mismatch`);
    }
    if (tc.expected.action) {
      assert.equal(res.action, tc.expected.action, `[${tc.id}] action mismatch`);
    }
    if (Object.prototype.hasOwnProperty.call(tc.expected, "next")) {
      assert.equal(res.next, tc.expected.next, `[${tc.id}] next mismatch`);
    }
    if (tc.expected.nextContains) {
      for (const piece of tc.expected.nextContains) {
        assert.ok(res.next && res.next.includes(piece), `[${tc.id}] expected next to include "${piece}", got "${res.next}"`);
      }
    }
    if (tc.expected.flagCodes) {
      const gotCodes = res.flags.map((f) => f.code);
      for (const code of tc.expected.flagCodes) {
        assert.ok(gotCodes.includes(code), `[${tc.id}] missing flag ${code}, got ${JSON.stringify(gotCodes)}`);
      }
    }
    if (tc.expected.hintContains) {
      assert.ok(
        res.hint && res.hint.toLowerCase().includes(tc.expected.hintContains.toLowerCase()),
        `[${tc.id}] expected hint containing "${tc.expected.hintContains}", got "${res.hint}"`
      );
    }
  }
});

test("deadline commitments preserve questions and refusals", () => {
  for (const draft of ["beleza faço isso hoje ainda", "I'll deliver today", "lo entrego hoy"])
    assert.equal(reviewMod.review(draft, {nowHour:14})?.risky, true, draft);
  for (const draft of ["não faço isso hoje", "talvez entrego hoje", "entrego hoje?"])
    assert.ok(!reviewMod.review(draft, {nowHour:14})?.risky, draft);
});

test("deterministic local rule latency p95 stays well below 50ms budget", () => {
  const times = [];
  for (let i = 0; i < 100; i++) {
    for (const tc of fixture.cases) {
      const t0 = performance.now();
      reviewMod.review(tc.draft, { windowMessages: tc.windowMessages || [], nowHour: 14 });
      times.push(performance.now() - t0);
    }
  }
  times.sort((a, b) => a - b);
  const p95 = times[Math.floor(times.length * 0.95)];
  assert.ok(p95 < 50, `Expected p95 < 50ms, measured ${p95.toFixed(3)}ms`);
});

test("cross-platform direct insults", () => {
  const cases = JSON.parse(fs.readFileSync(path.join(__dirname,"fixtures/direct-insults.json"),"utf8"));
  for (const [draft, expected] of Object.entries(cases)) {
    assert.equal(Boolean(reviewMod.review(draft, {nowHour:14})?.risky), expected, draft);
  }
});
