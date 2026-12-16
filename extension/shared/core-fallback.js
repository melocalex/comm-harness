(function (globalScope) {
  function detectPlatform(hostname) {
    const h = String(hostname || "").toLowerCase();
    if (h.includes("telegram.org")) return "telegram";
    if (h.includes("slack.com")) return "slack";
    if (h.includes("whatsapp.com")) return "whatsapp";
    return "other";
  }

  function normalize(str) {
    return String(str || "")
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "")
      .toLowerCase();
  }

  function isShortCorrection(draft) {
    const trimmed = String(draft || "").trim();
    if (!trimmed) return true;
    if (trimmed.startsWith("*")) return true;
    const words = trimmed.split(/\s+/).filter(Boolean);
    return words.length <= 2 && trimmed.length <= 18;
  }

  function detectDecisionPressure(windowMessages) {
    const phrases = [
      "preciso saber agora",
      "me confirma agora",
      "fechamos agora",
      "ate hoje",
      "sim ou nao",
      "urgente",
      "need an answer now",
      "need to know today",
      "yes or no",
      "can you commit",
      "asap",
      "before eod",
      "approve now",
      "necesito saber ahora",
      "confirmame ahora",
      "cerramos hoy",
      "si o no",
      "para hoy mismo",
      "puedes comprometerte",
    ];
    const incoming = (windowMessages || []).slice(-4).filter((m) => m.who !== "me");
    return incoming.some((m) => {
      const n = normalize(m.text);
      return phrases.some((p) => n.includes(p));
    });
  }

  /**
   * Offline Tier 0 fallback when the local macOS Swift Core daemon is not running.
   */
  function evaluateOfflineFallback({
    draft,
    windowMessages = [],
    recentSentTimestamps = [],
    kind = "dm",
    stealthMode = true,
    nowMs = Date.now(),
  }) {
    const text = String(draft || "").trim();
    const reasons = [];
    let action = "pass";
    let verdict = "GREEN";
    let severity = "C0";

    const burstWindowMs = kind === "dm" ? 45_000 : 60_000;
    const recentCount = recentSentTimestamps.filter((ts) => nowMs - ts <= burstWindowMs).length;

    if (recentCount >= 2 && !isShortCorrection(text)) {
      reasons.push({ code: "BURST_N", detail: `${recentCount + 1} in a row` });
      action = "hold_burst_newline";
      verdict = "YELLOW";
      severity = "C1";
    }

    const exclaims = (text.match(/!/g) || []).length;
    if (exclaims >= 3) {
      reasons.push({ code: "EXCLAIM_EXCESS", detail: `${exclaims} exclamations` });
      if (action === "pass") {
        action = "warn_chip";
        verdict = "YELLOW";
        severity = "C1";
      }
    }

    const letters = text.replace(/[^A-Za-zÀ-ÿ]/g, "");
    const upper = letters.replace(/[^A-ZÀ-Ý]/g, "");
    if (letters.length >= 14 && upper.length / letters.length >= 0.65) {
      reasons.push({ code: "CAPS_EXCESS" });
      if (action === "pass") {
        action = "warn_chip";
        verdict = "YELLOW";
        severity = "C1";
      }
    }

    const decisionPressure = detectDecisionPressure(windowMessages);
    if (decisionPressure) {
      reasons.push({ code: "DECISION_PRESSURE" });
      if (action === "pass") {
        action = "offer_wait_decision";
        verdict = "YELLOW";
        severity = "C1";
      }
    }

    let chipText = "";
    let headline = "";
    let subline = null;
    if (action === "hold_burst_newline") {
      chipText = stealthMode ? "combine · ⏎⏎" : `${recentCount + 1} in a row · held`;
      headline = stealthMode ? "combine draft" : "Burst held — combine into one message";
      subline = "⏎ newline · ⏎⏎ send";
    } else if (action === "offer_wait_decision") {
      chipText = stealthMode ? "defer?" : "wait is an option";
      headline = stealthMode ? "hold or reply later" : "Put on the spot — waiting is an option";
      subline = stealthMode ? "waiting is an option" : "Buy time or sleep on it before committing.";
    } else if (action === "warn_chip") {
      chipText = stealthMode ? "polish tone" : "check tone";
      headline = stealthMode ? "polish tone" : "Check tone before sending";
    }

    return {
      verdict,
      severity,
      action,
      reasons,
      myUnansweredCount: recentCount,
      presentation: {
        stealthMode,
        dotStyle: verdict === "GREEN" ? "hidden" : stealthMode ? "neutral" : "amber",
        chipText,
        headline,
        subline,
        audienceBadge: stealthMode ? "·" : "web",
      },
      decisionSupport: decisionPressure
        ? {
            detected: true,
            prompt: stealthMode ? "Defer or buy time?" : "Waiting is an option — buy time or park this.",
            waitReplyOption: (() => {
              const n = normalize(text + " " + (windowMessages || []).map((m) => m.text).join(" "));
              if (n.includes("nao") || n.includes("voce") || n.includes("fechamos")) {
                return "Deixa eu olhar com calma e te retorno já.";
              }
              if (n.includes("necesito") || n.includes("puedes") || n.includes("hoy") || n.includes("manana") || n.includes("cerramos")) {
                return "Déjame revisarlo con calma y te confirmo en un rato.";
              }
              return "Let me look this over and get back to you shortly.";
            })(),
            suggestedWaitMinutes: 60,
          }
        : null,
      recalledMemories: [],
      evaluatedByLLM: false,
      offlineFallback: true,
    };
  }

  const exported = {
    detectPlatform,
    normalize,
    isShortCorrection,
    detectDecisionPressure,
    evaluateOfflineFallback,
  };

  if (typeof module !== "undefined" && module.exports) {
    module.exports = exported;
  } else {
    globalScope.CommHarnessFallback = exported;
  }
})(typeof globalThis !== "undefined" ? globalThis : window);
