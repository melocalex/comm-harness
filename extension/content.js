(() => {
  const Fallback = window.CommHarnessFallback;
  const platform = Fallback.detectPlatform(window.location.hostname);
  if (platform === "other") return;

  let stealthMode = true;
  let panicMode = false;
  let lastDecision = null;
  let lastBrief = null;
  let lastBriefedRoomKey = "";
  let lastEvalDraft = "";
  let evalTimer = null;
  let lastBurstReturnTs = 0;
  let bypassNextEnter = false;
  const sentTimestampsByConv = new Map();

  // Load initial mode from extension storage & sync with local macOS Core bridge
  chrome.storage.local.get(["stealthMode", "panicMode"], (res) => {
    if (res.stealthMode !== undefined) stealthMode = res.stealthMode;
    if (res.panicMode !== undefined) panicMode = res.panicMode;
  });

  function bridgeFetch(path, method = "GET", body = null) {
    return new Promise((resolve) => {
      try {
        chrome.runtime.sendMessage({ type: "BRIDGE_FETCH", path, method, body }, (resp) => {
          if (chrome.runtime.lastError || !resp) {
            resolve({ ok: false, offline: true });
            return;
          }
          resolve(resp);
        });
      } catch {
        resolve({ ok: false, offline: true });
      }
    });
  }

  // MARK: - Platform DOM Adapters (Telegram Web, Slack Web, WhatsApp Web)

  function getComposerElement() {
    if (platform === "telegram") {
      return (
        document.querySelector("#editable-message-text") ||
        document.querySelector(".input-message-input[contenteditable='true']") ||
        document.querySelector("[contenteditable='true'][role='textbox']")
      );
    }
    if (platform === "slack") {
      return (
        document.querySelector('[data-qa="message_input"] [contenteditable="true"]') ||
        document.querySelector('.ql-editor[contenteditable="true"]')
      );
    }
    if (platform === "whatsapp") {
      return (
        document.querySelector('footer [contenteditable="true"][role="textbox"]') ||
        document.querySelector('footer [contenteditable="true"]')
      );
    }
    return null;
  }

  function readDraft(el) {
    if (!el) return "";
    return (el.innerText || el.textContent || "").replace(/\u200B/g, "").trim();
  }

  function writeDraft(el, newText) {
    if (!el) return false;
    el.focus();
    try {
      const sel = window.getSelection();
      const range = document.createRange();
      range.selectNodeContents(el);
      sel.removeAllRanges();
      sel.addRange(range);
      document.execCommand("insertText", false, newText);
      el.dispatchEvent(new InputEvent("input", { bubbles: true, inputType: "insertText", data: newText }));
      return true;
    } catch {
      el.textContent = newText;
      el.dispatchEvent(new Event("input", { bubbles: true }));
      return true;
    }
  }

  function insertNewline(el) {
    if (!el) return;
    el.focus();
    document.execCommand("insertLineBreak");
    el.dispatchEvent(new InputEvent("input", { bubbles: true, inputType: "insertLineBreak" }));
  }

  function getConversationRef() {
    let title = "Chat";
    let workspace = window.location.hostname;
    let convId = window.location.pathname + window.location.hash;
    let kind = "dm";

    if (platform === "telegram") {
      const titleEl =
        document.querySelector(".MiddleHeader .fullName") ||
        document.querySelector(".chat-info .peer-title") ||
        document.querySelector(".top .peer-title");
      title = (titleEl?.textContent || document.title || "Telegram").trim();
      const peerMatch = (window.location.hash || "").match(/#(-?\d+|@[A-Za-z0-9_]+)/);
      if (peerMatch) {
        convId = peerMatch[1];
        if (convId.startsWith("-")) kind = "group";
      }
      workspace = "telegram-web";
    } else if (platform === "slack") {
      const titleEl =
        document.querySelector('[data-qa="channel_name"]') ||
        document.querySelector(".p-view_header__channel_title");
      title = (titleEl?.textContent || document.title || "Slack").trim();
      const parts = window.location.pathname.split("/").filter(Boolean);
      if (parts.length >= 3 && parts[0] === "client") {
        workspace = parts[1];
        convId = `${parts[1]}:${parts[2]}`;
      }
      if (title.startsWith("#")) kind = "channel";
    } else if (platform === "whatsapp") {
      const titleEl = document.querySelector("#main header span[title]");
      title = (titleEl?.getAttribute("title") || titleEl?.textContent || "WhatsApp").trim();
      convId = title.toLowerCase();
      workspace = "whatsapp-web";
    }

    return {
      platform,
      workspace,
      conversationId: convId || title.toLowerCase(),
      title,
      kind,
      keyStrength: platform === "whatsapp" ? "title" : "native",
      participantNames: [title],
    };
  }

  function readRecentWindow() {
    const out = [];
    if (platform === "telegram") {
      const nodes = Array.from(document.querySelectorAll(".Message, .bubble")).slice(-8);
      for (const n of nodes) {
        const textEl = n.querySelector(".text-content, .message");
        const txt = (textEl?.textContent || "").trim();
        if (!txt) continue;
        const isOut = n.classList.contains("own") || n.classList.contains("is-out");
        out.push({ who: isOut ? "me" : "them", text: txt.slice(0, 240) });
      }
    } else if (platform === "slack") {
      const nodes = Array.from(document.querySelectorAll('[data-qa="message-text"], .p-rich_text_section')).slice(-8);
      for (const n of nodes) {
        const txt = (n.textContent || "").trim();
        if (!txt) continue;
        out.push({ who: "them", text: txt.slice(0, 240) });
      }
    } else if (platform === "whatsapp") {
      const nodes = Array.from(document.querySelectorAll(".message-in, .message-out")).slice(-8);
      for (const n of nodes) {
        const textEl = n.querySelector(".selectable-text");
        const txt = (textEl?.textContent || "").trim();
        if (!txt) continue;
        out.push({ who: n.classList.contains("message-out") ? "me" : "them", text: txt.slice(0, 240) });
      }
    }
    return out;
  }

  // MARK: - Subtle Monochrome Chip & Intervention Panel

  let chipEl = null;
  let panelEl = null;

  function ensureChip() {
    if (chipEl) return chipEl;
    chipEl = document.createElement("button");
    chipEl.id = "ch-stealth-chip";
    chipEl.type = "button";
    chipEl.style.display = "none";
    chipEl.addEventListener("click", (e) => {
      e.preventDefault();
      e.stopPropagation();
      if (lastDecision) {
        showPanel(lastDecision);
        if (lastDecision.severity !== "C3") {
          requestRewrite(lastDecision.decisionSupport?.detected ? "buy_time" : "minimal_edit");
        }
      } else if (lastBrief) {
        const syntheticDecision = {
          severity: "C1",
          presentation: {
            stealthMode,
            dotStyle: lastBrief.recommendedWaitMinutes !== 0 ? "amber" : "neutral",
            headline: stealthMode ? lastBrief.stealthWaitLabel : `${lastBrief.waitLabel} — ${lastBrief.summary}`,
            subline: stealthMode ? "Suggested phrasing ready" : `Voice: ${lastBrief.voiceMode} · Mood: ${lastBrief.roomMood}`,
            audienceBadge: stealthMode ? "·" : lastBrief.roomTitle,
          },
          recalledMemories: lastBrief.recalledMemories || [],
          decisionSupport: { waitReplyOption: lastBrief.buyTimeReply },
        };
        showPanel(syntheticDecision, { rewritten: lastBrief.suggestedReply }, false);
      }
    });
    document.body.appendChild(chipEl);
    return chipEl;
  }

  function updateChip(decision) {
    const chip = ensureChip();
    if (!decision || panicMode) {
      chip.style.display = "none";
      return;
    }
    const p = decision.presentation;
    if (!p || (p.dotStyle === "hidden" && !p.chipText)) {
      chip.style.display = "none";
      return;
    }
    chip.className = `ch-chip ch-dot-${p.dotStyle} ${p.stealthMode ? "ch-stealth" : "ch-normal"}`;
    chip.innerHTML = `<span class="ch-dot"></span>${p.chipText ? `<span class="ch-text">${escapeHtml(p.chipText)}</span>` : ""}${
      p.audienceBadge && p.audienceBadge !== "·" ? `<span class="ch-badge">${escapeHtml(p.audienceBadge)}</span>` : ""
    }`;
    chip.style.display = "inline-flex";
  }

  function hidePanel() {
    if (panelEl) panelEl.style.display = "none";
  }

  function showPanel(decision, rewrite = null, loading = false) {
    if (!panelEl) {
      panelEl = document.createElement("div");
      panelEl.id = "ch-panel";
      document.body.appendChild(panelEl);
    }
    const p = decision.presentation;
    const isStealth = p?.stealthMode ?? stealthMode;
    panelEl.className = `ch-panel ${isStealth ? "ch-stealth" : "ch-normal"}`;

    const memHtml =
      decision.recalledMemories && decision.recalledMemories.length > 0
        ? `<div class="ch-memory">${isStealth ? "note" : "Second Brain"}: ${escapeHtml(decision.recalledMemories[0].title)} — ${escapeHtml(
            decision.recalledMemories[0].excerpt
          )}</div>`
        : "";

    const rewriteHtml = loading
      ? `<div class="ch-rewrite ch-muted">Drafting option…</div>`
      : rewrite
      ? `<div class="ch-rewrite">${escapeHtml(rewrite.rewritten)}</div>`
      : decision.decisionSupport?.waitReplyOption
      ? `<div class="ch-rewrite">${escapeHtml(decision.decisionSupport.waitReplyOption)}</div>`
      : "";

    const applyText = rewrite?.rewritten || decision.decisionSupport?.waitReplyOption || "";

    panelEl.innerHTML = `
      <div class="ch-panel-head">
        <span class="ch-dot ch-dot-${p?.dotStyle || "neutral"}"></span>
        <span class="ch-headline">${escapeHtml(p?.headline || "draft check")}</span>
        <span class="ch-badge">${escapeHtml(p?.audienceBadge || "·")}</span>
        <button class="ch-close" data-act="close" type="button">✕</button>
      </div>
      ${p?.subline ? `<div class="ch-subline">${escapeHtml(p.subline)}</div>` : ""}
      ${memHtml}
      ${rewriteHtml}
      <div class="ch-actions">
        ${applyText && decision.severity !== "C3" ? `<button class="ch-btn ch-primary" data-act="apply" type="button">Apply</button>` : ""}
        ${decision.severity !== "C3" ? `<button class="ch-btn" data-act="polish" type="button">Tighten</button>` : ""}
        <button class="ch-btn" data-act="buy_time" type="button">Buy Time</button>
        <button class="ch-btn" data-act="wait" type="button">Wait 20m</button>
        <button class="ch-btn ch-link" data-act="keep" type="button">Keep</button>
      </div>
    `;

    panelEl.querySelector('[data-act="close"]')?.addEventListener("click", hidePanel);
    panelEl.querySelector('[data-act="apply"]')?.addEventListener("click", () => {
      const composer = getComposerElement();
      if (composer && applyText) {
        writeDraft(composer, applyText);
        bypassNextEnter = true;
      }
      hidePanel();
    });
    panelEl.querySelector('[data-act="polish"]')?.addEventListener("click", () => requestRewrite("minimal_edit"));
    panelEl.querySelector('[data-act="buy_time"]')?.addEventListener("click", () => requestRewrite("buy_time"));
    panelEl.querySelector('[data-act="wait"]')?.addEventListener("click", async () => {
      const conv = getConversationRef();
      const draft = readDraft(getComposerElement());
      await bridgeFetch("/v1/decisions", "POST", {
        title: `Wait in ${conv.title}`,
        situation: draft || conv.title,
        entityKey: `${conv.platform}:${conv.workspace}:${conv.conversationId}`,
        choice: "wait",
        status: "waiting",
        reasoning: "Deferred from web chat gate",
        waitMinutes: 20,
      });
      hidePanel();
    });
    panelEl.querySelector('[data-act="keep"]')?.addEventListener("click", () => {
      bypassNextEnter = true;
      hidePanel();
    });

    panelEl.style.display = "block";
  }

  function escapeHtml(s) {
    return String(s || "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  // MARK: - Evaluation & Rewrite Calls

  async function evaluateCurrentDraft(isSendIntent = false) {
    if (panicMode) return null;
    const composer = getComposerElement();
    const draft = readDraft(composer);
    if (!draft) {
      lastDecision = null;
      updateChip(null);
      hidePanel();
      return null;
    }

    const conv = getConversationRef();
    const windowMessages = readRecentWindow();
    const resp = await bridgeFetch("/v1/evaluate", "POST", {
      conversation: conv,
      draft,
      window: windowMessages,
      hasAttachment: false,
      isSendIntent,
      useLLM: draft.length >= 20,
    });

    let decision;
    if (resp.ok && resp.data) {
      decision = resp.data;
      stealthMode = decision.presentation?.stealthMode ?? stealthMode;
    } else {
      const key = `${conv.platform}:${conv.conversationId}`;
      const history = sentTimestampsByConv.get(key) || [];
      decision = Fallback.evaluateOfflineFallback({
        draft,
        windowMessages,
        recentSentTimestamps: history,
        kind: conv.kind,
        stealthMode,
      });
    }

    lastDecision = decision;
    updateChip(decision);
    return decision;
  }

  async function requestRewrite(mode) {
    if (!lastDecision) return;
    showPanel(lastDecision, null, true);
    const conv = getConversationRef();
    const draft = readDraft(getComposerElement());
    const resp = await bridgeFetch("/v1/rewrite", "POST", {
      request: {
        conversation: conv,
        draft,
        window: readRecentWindow(),
        hasAttachment: false,
        isSendIntent: true,
        useLLM: true,
      },
      mode,
    });
    if (resp.ok && resp.data) {
      showPanel(lastDecision, resp.data, false);
    } else {
      const waitFallback = lastDecision.decisionSupport?.waitReplyOption || "Let me think on this and get back to you shortly.";
      showPanel(
        lastDecision,
        { rewritten: mode === "buy_time" ? waitFallback : draft, mode, passedInvariants: true, providerId: "offline" },
        false
      );
    }
  }

  function recordLocalSend() {
    const conv = getConversationRef();
    const key = `${conv.platform}:${conv.conversationId}`;
    const arr = (sentTimestampsByConv.get(key) || []).filter((ts) => Date.now() - ts <= 120_000);
    arr.push(Date.now());
    sentTimestampsByConv.set(key, arr);
    bridgeFetch("/v1/sent", "POST", { conversation: conv, outcomeKind: "clean_send" });
  }

  // Proactive Pre-Draft Room Briefing: reads the room BEFORE the user even types
  async function runProactiveRoomBrief() {
    if (panicMode) return;
    const conv = getConversationRef();
    const windowMessages = readRecentWindow();
    if (!windowMessages.length) return;
    const lastText = windowMessages[windowMessages.length - 1]?.text || "";
    const roomKey = `${conv.conversationId}::${lastText.slice(0, 60)}`;
    if (roomKey === lastBriefedRoomKey) return;
    lastBriefedRoomKey = roomKey;

    const resp = await bridgeFetch("/v1/room/brief", "POST", {
      conversation: conv,
      window: windowMessages,
    });
    if (!resp.ok || !resp.data) return;
    lastBrief = resp.data;

    // Only surface proactive chip if the room has no active draft yet
    const draft = readDraft(getComposerElement());
    if (!draft) {
      const chip = ensureChip();
      const label = stealthMode ? resp.data.stealthWaitLabel : `${resp.data.waitLabel} · ${resp.data.roomMood}`;
      chip.className = `ch-chip ch-dot-${resp.data.recommendedWaitMinutes !== 0 ? (stealthMode ? "neutral" : "amber") : "neutral"} ${stealthMode ? "ch-stealth" : "ch-normal"}`;
      chip.innerHTML = `<span class="ch-dot"></span><span class="ch-text">${escapeHtml(label)}</span>`;
      chip.style.display = "inline-flex";
    }
  }

  // Watch room switches & incoming messages proactively every 2.5s (lightweight, deduplicated)
  setInterval(() => {
    const composer = getComposerElement();
    if (!composer) return;
    if (!readDraft(composer)) {
      runProactiveRoomBrief();
    }
  }, 2500);

  // MARK: - Listeners (Typing & Capture-Phase Enter Interception)

  document.addEventListener("input", () => {
    const composer = getComposerElement();
    if (!composer) return;
    const draft = readDraft(composer);
    if (draft === lastEvalDraft) return;
    lastEvalDraft = draft;
    clearTimeout(evalTimer);
    evalTimer = setTimeout(() => evaluateCurrentDraft(false), 380);
  });

  document.addEventListener(
    "keydown",
    (e) => {
      // Alt+Shift+H -> Toggle Office Stealth Mode
      if (e.altKey && e.shiftKey && (e.key === "H" || e.key === "h")) {
        e.preventDefault();
        stealthMode = !stealthMode;
        chrome.storage.local.set({ stealthMode });
        bridgeFetch("/v1/mode", "POST", { stealthMode });
        evaluateCurrentDraft(false);
        return;
      }

      // Alt+1..7 -> One-key room label
      if (e.altKey && !e.shiftKey && !e.metaKey && !e.ctrlKey && /^[1-7]$/.test(e.key)) {
        e.preventDefault();
        const conv = getConversationRef();
        bridgeFetch("/v1/label", "POST", { conversation: conv, digit: Number(e.key) }).then(() => {
          evaluateCurrentDraft(false);
        });
        return;
      }

      if (e.key === "Escape") {
        hidePanel();
        return;
      }

      if (e.key !== "Enter" || e.shiftKey || e.ctrlKey || e.metaKey || e.altKey || e.isComposing) {
        return;
      }

      const composer = getComposerElement();
      if (!composer || !composer.contains(document.activeElement)) return;
      if (panicMode) return;

      if (bypassNextEnter) {
        bypassNextEnter = false;
        recordLocalSend();
        hidePanel();
        return;
      }

      const decision = lastDecision;
      if (!decision || decision.action === "pass" || decision.action === "warn_chip") {
        recordLocalSend();
        return;
      }

      // Burst Buffer: swallow Enter -> insert newline; double-Enter within 700ms sends combined block!
      if (decision.action === "hold_burst_newline") {
        const now = Date.now();
        if (now - lastBurstReturnTs <= 700) {
          lastBurstReturnTs = 0;
          recordLocalSend();
          hidePanel();
          return;
        }
        e.preventDefault();
        e.stopImmediatePropagation();
        lastBurstReturnTs = now;
        insertNewline(composer);
        return;
      }

      // C2, C3, or Decision Pressure -> hold Enter & open subtle panel
      if (
        decision.action === "intercept_panel" ||
        decision.action === "intercept_hard_c3" ||
        decision.action === "offer_wait_decision"
      ) {
        e.preventDefault();
        e.stopImmediatePropagation();
        showPanel(decision);
        if (decision.severity !== "C3") {
          requestRewrite(decision.action === "offer_wait_decision" ? "buy_time" : "minimal_edit");
        }
      }
    },
    true // capture phase: fires before Telegram/Slack/WhatsApp send handlers
  );
})();
