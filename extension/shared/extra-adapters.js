(() => {
  /**
   * M5 Opt-in Extra Site Adapters (GitHub PRs, Linear, Jira, LinkedIn, X).
   * Explicitly disabled until the user grants optional_host_permissions.
   * Never auto-approves PRs, never merges, never changes issue status, and preserves code/links/line refs.
   */
  const EXTRA_SITES = {
    "github.com": { kind: "code_review", enabledByDefault: false },
    "linear.app": { kind: "issue_tracker", enabledByDefault: false },
    "atlassian.net": { kind: "issue_tracker", enabledByDefault: false },
    "linkedin.com": { kind: "public_post", enabledByDefault: false },
    "x.com": { kind: "public_post", enabledByDefault: false },
  };

  function reviewCodeReviewComment(draft, ctx = {}) {
    const text = String(draft || "").trim();
    if (!text) return null;
    const isSarcasticOrBlunt = /\b(why would you do this|obviously broken|makes no sense|did you even test|what is this garbage|horrible code)\b/i.test(text);
    if (!isSarcasticOrBlunt) return null;

    // Preserve inline code, fenced code, URLs, and line references (e.g. L42)
    const preservedRefs = (text.match(/`[^`]+`|https?:\/\/\S+|#?\bL\d+\b|#\d+/g) || []).join(" ");
    const suffix = preservedRefs ? ` (${preservedRefs})` : "";
    return {
      risky: false,
      action: "suggest",
      badge: ctx.isPendingReview ? "Pending PR review · Tone check" : "PR comment · Tone check",
      suggestedRewrite: `Could we clarify the tradeoff here and add a targeted test covering this edge case?${suffix}`,
      preservesReviewState: true,
      neverMutatesStatus: true,
    };
  }

  function reviewPublicPost(draft, ctx = {}) {
    const text = String(draft || "").trim();
    if (!text) return null;
    if (ctx.isHeatedThread && !ctx.directlyTagged) {
      return {
        risky: false,
        action: "suggest",
        badge: "Public post · Worth posting?",
        recommendedFirst: "Skip",
        explanation: "Public reply in a heated thread where you weren't tagged — skipping is often stronger.",
      };
    }
    return null;
  }

  const api = { EXTRA_SITES, reviewCodeReviewComment, reviewPublicPost };
  if (typeof module !== "undefined") module.exports = api;
  else window.CGuardExtraAdapters = api;
})();
