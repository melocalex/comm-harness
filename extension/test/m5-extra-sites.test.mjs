import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import extra from "../shared/extra-adapters.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

test("M5 extra site permissions are strictly optional and disabled by default", () => {
  const manifest = JSON.parse(fs.readFileSync(path.join(__dirname, "..", "manifest.json"), "utf8"));
  assert.ok(Array.isArray(manifest.optional_host_permissions), "Extra sites must live under optional_host_permissions");
  const activeMatches = manifest.content_scripts.flatMap((c) => c.matches);
  for (const host of ["github.com", "linear.app", "linkedin.com", "x.com"]) {
    assert.ok(!activeMatches.some((m) => m.includes(host)), `${host} must NOT be active by default`);
  }
});

test("M5 GitHub PR review adapter softens sarcasm while preserving code, links, line refs and review state", () => {
  const res = extra.reviewCodeReviewComment(
    "Why would you do this on L42 in `parseToken()`? Obviously broken https://github.com/org/repo/pull/70",
    { isPendingReview: true }
  );
  assert.ok(res);
  assert.equal(res.preservesReviewState, true);
  assert.equal(res.neverMutatesStatus, true);
  assert.match(res.suggestedRewrite, /`parseToken\(\)`/);
  assert.match(res.suggestedRewrite, /L42/);
  assert.match(res.suggestedRewrite, /https:\/\/github\.com\/org\/repo\/pull\/70/);
});

test("M5 public post adapter recommends Skip first in heated non-tagged threads", () => {
  const res = extra.reviewPublicPost("This take is completely clueless.", { isHeatedThread: true, directlyTagged: false });
  assert.equal(res.recommendedFirst, "Skip");
});
