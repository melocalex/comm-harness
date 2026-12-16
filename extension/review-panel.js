(() => {
  const hostName = location.hostname;
  const mail = hostName === "mail.google.com";
  const isSlack = hostName === "app.slack.com";
  const isWhatsApp = hostName === "web.whatsapp.com";
  const isTelegram = hostName === "web.telegram.org";

  const EDITORS = {
    "mail.google.com": '.Am.Al.editable[contenteditable=true], [g_editable=true][role=textbox]',
    "app.slack.com": '[data-qa="message_input"] [contenteditable="true"], .ql-editor[contenteditable="true"]',
    "web.whatsapp.com": 'footer [contenteditable="true"][role="textbox"], footer [contenteditable="true"]',
    "web.telegram.org": '#editable-message-text, .input-message-input[contenteditable="true"]',
  };

  const selector = EDITORS[hostName];
  if (!selector || !window.CGuardReview) return;

  const { review, sendKey } = window.CGuardReview;
  const Questions = window.CGuardQuestions || null;
  const Safeguards = window.CGuardSafeguards || null;

  // Single authoritative state owner for active panel + per-composer state machine
  let current = null; // { el, host, root, id, targetSig, result, blocked, until, titleEl, badgeEl, overrideBtn }
  // Ephemeral UI choices stay with the exact composer and loaded source node.
  const questionChoices = new WeakMap();
  const replyPreferences = new WeakMap();
  let questionHost = null; // Compact question-navigation / quick-reply anchor when composer is empty
  let paused = false;
  let bridgeReview = false;
  let reviewEpoch = 0;
  let selfAliases = "Alex, @alex";
  let stealthMode = true;
  let positionTimer = null;
  let lastCheckAt = null;
  const composerStates = new WeakMap(); // el -> { state, revision, override: { id, expires } | null }
  const sentTimestampsByRoom = new Map();

  // Safe storage sync (works both in real MV3 extension and isolated fixture tests)
  try {
    if (chrome?.storage?.local?.get) {
      chrome.storage.local.get(["panicMode", "stealthMode", "bridgeReview", "selfAliases"], (data = {}) => {
        selfAliases = data.selfAliases ?? selfAliases;
        bridgeReview = Boolean(data.bridgeReview);
        paused = Boolean(data.panicMode);
        stealthMode = data.stealthMode !== false;
        if (paused) { closePanel(); closeQuestionBar(); }
      });
    }
    if (chrome?.storage?.onChanged?.addListener) {
      chrome.storage.onChanged.addListener((changes) => {
        if (changes.selfAliases) {
          selfAliases = changes.selfAliases.newValue ?? "Alex, @alex";
          closeQuestionBar();
        }
        if (changes.bridgeReview || changes.panicMode) reviewEpoch++;
        if (changes.bridgeReview) bridgeReview = !!changes.bridgeReview.newValue;
        if (changes.panicMode) {
          paused = Boolean(changes.panicMode.newValue);
          if (paused) { closePanel(); closeQuestionBar(); }
        }
        if (changes.stealthMode) {
          stealthMode = changes.stealthMode.newValue !== false;
          closeQuestionBar();
          if (current && current.el && current.el.isConnected) {
            const el = current.el;
            const res = current.result;
            const blk = current.blocked;
            closePanel();
            if (!paused && (!stealthMode || res.risky)) showPanel(el, res, blk);
          }
        }
      });
    }
  } catch {}

  function isExcludedEditor(el) {
    if (!el) return true;
    if (el.closest('[type=password], [type=search], [autocomplete=one-time-code], [autocomplete=current-password], [autocomplete=new-password], [role=searchbox]')) return true;
    const purpose = ["aria-label","data-placeholder","placeholder","name"].map(a => el.getAttribute(a)).join(" ");
    if (/\b(password|senha|otp|pin|verification code|código de verificação)\b/i.test(purpose)) return true;
    if (el.closest('[role="search"], [data-qa="top_nav_search"], .c-search_input')) return true;
    const aria = (el.getAttribute("aria-label") || "").toLowerCase();
    if (/^(search|pesquisar|buscar)\b/.test(aria)) return true;
    return false;
  }

  function findEditorFromNode(node) {
    if (!node || !node.closest) return null;
    const el = node.closest(selector);
    if (!el || isExcludedEditor(el)) return null;
    return el;
  }

  function getComposerScope(el) {
    if (!el) return null;
    if (isSlack) {
      return (
        el.closest('[data-qa="threads_flexpane"], .p-threads_flexpane, [data-qa="message_pane"], .p-message_pane, [data-qa="message_input"], .p-message_input, .p-message_input_field, footer') ||
        el.parentElement
      );
    }
    return (
      el.closest('[role="dialog"], .M9, .ip, .p-message_input_field, .p-message_input, footer, .Composer, .input-message-container') ||
      el.parentElement
    );
  }

  function draftRange(el) {
    const range = document.createRange();
    range.selectNodeContents(el);
    const boundary = mail && el.querySelector(".gmail_signature, .gmail_quote, .gmail_extra, [data-smartmail='gmail_signature']");
    if (boundary) range.setEndBefore(boundary);
    return range;
  }

  function readDraftText(el) {
    if (!el) return "";
    const copy = draftRange(el).cloneContents();
    copy.querySelectorAll("br").forEach((n) => n.replaceWith("\n"));
    copy.querySelectorAll("div,p").forEach((n) => n.prepend("\n"));
    return (copy.textContent || "").replace(/\u200b/g, "").trim();
  }

  function getComposerMeta(el) {
    const sc = getComposerScope(el);
    let roomTitle = "";
    let isThread = false;
    let isApp = false;
    let recipients = "";
    let scopeTag = "main";

    if (isSlack) {
      const inThread = Boolean(el.closest('[data-qa="threads_flexpane"], .p-threads_flexpane, [data-cguard-scope="thread"]'));
      isThread = inThread;
      scopeTag = inThread ? "thread" : "channel";
      const headerEl =
        (inThread && sc?.querySelector('[data-qa="thread_header_title"], .p-threads_flexpane_header__title')) ||
        document.querySelector('[data-qa="channel_name"], .p-view_header__channel_title, [data-qa="view_header_title"]');
      roomTitle = (headerEl?.textContent || "").trim();
      isApp = Boolean(
        document.querySelector('[data-qa="app_badge"], .c-app_badge') ||
        /\bAPP\b/.test((document.querySelector('[data-qa="view_header_title"]')?.parentElement?.textContent || ""))
      );
    } else if (mail) {
      recipients = [...(sc?.querySelectorAll("[email],[data-hovercard-id]") || [])]
        .map((n) => n.getAttribute("email") || n.dataset.hovercardId || "")
        .filter(Boolean)
        .sort()
        .join(",");
      roomTitle = recipients || "Gmail draft";
    } else if (isWhatsApp) {
      const h = document.querySelector("#main header span[title], #main header span");
      roomTitle = (h?.getAttribute("title") || h?.textContent || "").trim();
    } else if (isTelegram) {
      const h = document.querySelector(".MiddleHeader .fullName, .chat-info .peer-title, .top .peer-title");
      roomTitle = (h?.textContent || "").trim();
    }

    let audienceLabel = "";
    if (isSlack) {
      if (isApp && roomTitle) audienceLabel = `Slack app · ${roomTitle}`;
      else if (isThread && roomTitle) audienceLabel = `Thread · ${roomTitle}`;
      else if (roomTitle) audienceLabel = `Work · ${roomTitle}`;
    } else if (mail) {
      audienceLabel = recipients ? `Email · ${recipients.split(",")[0]}` : "Email";
    } else if (roomTitle) {
      audienceLabel = roomTitle;
    }

    const roomId = `${hostName}:${location.pathname}:${location.hash}:${scopeTag}:${roomTitle}:${recipients}`;
    return { roomTitle, isThread, isApp, recipients, scopeTag, audienceLabel, roomId };
  }

  function readRecentContext(el) {
    const out = [];
    const sc = getComposerScope(el);
    if (isSlack) {
      const container = sc?.closest('[data-qa="threads_flexpane"], [data-qa="message_pane"]') || document;
      const nodes = [...container.querySelectorAll('[data-qa="message-text"], .p-rich_text_section')].slice(-6);
      for (const n of nodes) {
        if (el.contains(n)) continue;
        const t = (n.textContent || "").trim();
        if (t) out.push({ who: "them", text: t.slice(0, 240) });
      }
    } else if (isWhatsApp) {
      const nodes = [...document.querySelectorAll(".message-in, .message-out")].slice(-6);
      for (const n of nodes) {
        const t = (n.querySelector(".selectable-text")?.textContent || n.textContent || "").trim();
        if (t) out.push({ who: n.classList.contains("message-out") ? "me" : "them", text: t.slice(0, 240) });
      }
    } else if (isTelegram) {
      const nodes = [...document.querySelectorAll(".Message, .bubble")].slice(-6);
      for (const n of nodes) {
        const t = (n.querySelector(".text-content, .message")?.textContent || "").trim();
        if (t) out.push({ who: n.classList.contains("own") || n.classList.contains("is-out") ? "me" : "them", text: t.slice(0, 240) });
      }
    }
    return out;
  }

  function getTargetKey(el) {
    const meta = getComposerMeta(el);
    return JSON.stringify([meta.roomId, readDraftText(el)]);
  }

  function getTargetSignature(el) {
    return getComposerMeta(el).roomId;
  }

  function getComposerState(el) {
    let st = composerStates.get(el);
    if (!st) {
      st = { state: "idle", revision: 0, override: null };
      composerStates.set(el, st);
    }
    return st;
  }

  function recentSentCountForRoom(roomId) {
    const now = Date.now();
    const list = (sentTimestampsByRoom.get(roomId) || []).filter((ts) => now - ts <= 30_000);
    sentTimestampsByRoom.set(roomId, list);
    return list.length;
  }

  function recordConfirmedSend(el) {
    const meta = getComposerMeta(el);
    const now = Date.now();
    const list = (sentTimestampsByRoom.get(meta.roomId) || []).filter((ts) => now - ts <= 30_000);
    list.push(now);
    sentTimestampsByRoom.set(meta.roomId, list);
  }

  function clearComposerClasses(el) {
    if (!el) return;
    el.classList.remove("cguard-held", "cguard-held-warn");
  }

  function closePanel() {
    clearInterval(positionTimer);
    positionTimer = null;
    if (!current) return;
    current.removePrivacyListener?.();
    clearTimeout(current.maskTimer);
    clearComposerClasses(current.el);
    current.host.remove();
    current = null;
  }

  function isHostLightTheme() {
    try {
      const bg = getComputedStyle(document.body).backgroundColor;
      const m = bg.match(/rgba?\((\d+),\s*(\d+),\s*(\d+)/);
      if (!m) return false;
      const lum = (0.299 * Number(m[1]) + 0.587 * Number(m[2]) + 0.114 * Number(m[3])) / 255;
      return lum > 0.65;
    } catch {
      return false;
    }
  }

  function showPanel(el, result, blocked) {
    if (stealthMode && !result.risky) { closePanel(); return; }
    const id = getTargetKey(el);
    const targetSig = getTargetSignature(el);
    const meta = getComposerMeta(el);
    const st = getComposerState(el);

    // Smooth in-place update when panel is already open for the same editor & room (ZERO flicker per letter!)
    if (current && current.el === el && current.targetSig === targetSig) {
      current.id = id;
      current.result = result;
      current.root.querySelector('[data-act="goal"]').hidden = !result.risky;
      current.root.querySelector('[data-act="goal"]').selectedIndex = 0;
      if (blocked) current.blocked = true;
      current.titleEl.textContent = stealthMode
        ? result.risky
          ? current.blocked ? "Draft check — hold before sending" : "Draft check — review wording"
          : "Optional phrasing edit"
        : current.blocked
        ? "Hold on — blocked before sending"
        : result.severity === "C3"
        ? "Direct insult — review before sending"
        : result.severity === "C2"
        ? "Pause — review before sending"
        : "English suggestion";
      const previewTextEl = current.root.querySelector(".preview-text");
      const previewLabelEl = current.root.querySelector(".preview-label");
      const replaceBtn = current.root.querySelector('[data-act="replace"]');
      if (result.risky && current.overrideBtn.hidden) {
        current.overrideBtn.hidden = false;
        current.until = Date.now() + Math.max(5, Number(result.holdSeconds || 5)) * 1000;
      }
      if (stealthMode) { current.mask(); return; }
      if (result.next) {
        previewLabelEl.textContent = result.suggestionLabel || "Suggested replacement";
        previewTextEl.textContent = result.next;
        replaceBtn.disabled = false;
      } else {
        previewLabelEl.textContent = "No safe replacement — rewrite or wait";
        previewTextEl.textContent = "Clear the draft and rewrite what you actually need, or wait before replying.";
        replaceBtn.disabled = true;
      }
      return;
    }

    closePanel();

    const host = document.createElement("div");
    host.id = "cguard-review";
    host.setAttribute("data-cguard-state", result.risky ? "held" : "suggest");
    const root = host.attachShadow({ mode: "open" });

    const light = isHostLightTheme();
    const holdSeconds = Math.max(0, Number(result.holdSeconds || 0));
    const until = Date.now() + holdSeconds * 1000;

    const dotColor = stealthMode
      ? "#a1a1aa"
      : result.severity === "C3"
      ? "#ef4444"
      : result.risky || result.action === "burst_warn"
      ? "#f59e0b"
      : "#34d399";

    const headlineText = stealthMode
      ? result.risky
        ? blocked
          ? "Draft check — hold before sending"
          : "Draft check — review wording"
        : "Optional phrasing edit"
      : blocked
      ? "Hold on — blocked before sending"
      : result.severity === "C3"
      ? "Direct insult — review before sending"
      : result.severity === "C2"
      ? "Pause — commitment pressure detected"
      : result.action === "burst_warn"
      ? "Burst detected — combine into one message"
      : "English suggestion";

    const surfaceBg = light ? "#ffffff" : "#141518";
    const headerBg = light ? "#f6f7f9" : "#18191d";
    const borderCol = light ? "#d4d7de" : "#3a3b42";
    const dividerCol = light ? "#e6e8ee" : "#26272c";
    const fgCol = light ? "#141518" : "#ececef";
    const mutedCol = light ? "#5e6270" : "#9b9ca6";
    const insetBg = light ? "#f4f5f8" : "#0f1013";
    const timingBg = light ? "#fdf7eb" : "#1c1d22";
    const timingBorder = light ? "#ebd7ae" : "#3a3220";
    const timingFg = light ? "#925c0b" : "#f5c469";

    root.innerHTML = `
      <style>
        [hidden] { display:none !important; }
        :host {
          all: initial;
          position: fixed;
          z-index: 2147483647;
          display: block;
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", Inter, system-ui, sans-serif;
          font-size: 13px;
          line-height: 1.4;
          color: ${fgCol};
          box-sizing: border-box;
        }
        * { box-sizing: border-box; }
        .card {
          background: ${surfaceBg};
          border: 1px solid ${borderCol};
          border-radius: 12px;
          box-shadow: 0 14px 36px rgba(0, 0, 0, 0.42);
          overflow: hidden;
        }
        .head {
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 8px;
          padding: 9px 13px;
          background: ${headerBg};
          border-bottom: 1px solid ${dividerCol};
        }
        .head-left {
          display: flex;
          align-items: center;
          gap: 8px;
          min-width: 0;
        }
        .dot {
          width: 8px;
          height: 8px;
          border-radius: 50%;
          background: ${dotColor};
          flex-shrink: 0;
        }
        .title {
          font-size: 12.5px;
          font-weight: 600;
          color: ${fgCol};
          white-space: nowrap;
          overflow: hidden;
          text-overflow: ellipsis;
        }
        .badge {
          font-size: 11px;
          font-weight: 500;
          font-variant-numeric: tabular-nums;
          padding: 2px 8px;
          border-radius: 6px;
          flex-shrink: 0;
          background: ${result.risky && !stealthMode ? "#2a191b" : light ? "#eceef3" : "#23242a"};
          color: ${result.risky && !stealthMode ? "#f87171" : mutedCol};
          border: 1px solid ${result.risky && !stealthMode ? "#4a2226" : dividerCol};
        }
        .body {
          padding: 11px 13px 12px;
          display: flex;
          flex-direction: column;
          gap: 9px;
        }
        .flags {
          display: flex;
          flex-wrap: wrap;
          gap: 6px;
        }
        .chip {
          font-size: 11px;
          font-weight: 500;
          padding: 2px 8px;
          border-radius: 999px;
          border: 1px solid transparent;
        }
        .chip-danger {
          background: ${stealthMode ? "#232429" : light ? "#fdeced" : "#2d1619"};
          border-color: ${stealthMode ? "#34353d" : light ? "#f3c0c4" : "#5c262c"};
          color: ${stealthMode ? "#d4d4d8" : light ? "#b4232c" : "#fca5a5"};
        }
        .chip-warn {
          background: ${stealthMode ? "#232429" : light ? "#fef6e4" : "#2c2213"};
          border-color: ${stealthMode ? "#34353d" : light ? "#f0d49a" : "#5a431f"};
          color: ${stealthMode ? "#d4d4d8" : light ? "#9a6008" : "#fcd34d"};
        }
        .chip-neutral {
          background: ${light ? "#eef0f5" : "#1e2027"};
          border-color: ${light ? "#d7dbe6" : "#323540"};
          color: ${light ? "#4a4f5e" : "#b5b8c5"};
        }
        .timing {
          background: ${timingBg};
          border: 1px solid ${timingBorder};
          color: ${stealthMode ? fgCol : timingFg};
          border-radius: 8px;
          padding: 7px 10px;
          font-size: 11.5px;
          font-weight: 500;
        }
        .preview {
          background: ${insetBg};
          border: 1px solid ${dividerCol};
          border-radius: 8px;
          padding: 8px 10px;
        }
        .preview-label {
          font-size: 11px;
          color: ${mutedCol};
          margin-bottom: 4px;
        }
        .preview-text {
          font-size: 12.5px;
          color: ${fgCol};
          white-space: pre-wrap;
          overflow-wrap: anywhere;
          max-height: 18vh;
          overflow-y: auto;
          margin: 0;
        }
        .hint {
          font-size: 11px;
          color: ${mutedCol};
        }
        .actions {
          display: flex;
          flex-wrap: wrap;
          align-items: center;
          gap: 6px;
          padding-top: 2px;
        }
        button {
          font-family: inherit;
          font-size: 11.5px;
          font-weight: 500;
          padding: 5px 10px;
          border-radius: 7px;
          cursor: pointer;
          border: 1px solid ${light ? "#cfd3dc" : "#343640"};
          background: ${light ? "#f3f4f7" : "#22242b"};
          color: ${fgCol};
        }
        button:hover:not(:disabled) {
          filter: brightness(1.08);
        }
        button.primary {
          background: ${light ? "#141518" : "#f4f4f5"};
          color: ${light ? "#ffffff" : "#111215"};
          border-color: transparent;
          font-weight: 600;
        }
        button.override {
          margin-left: auto;
          background: transparent;
          border-color: ${light ? "#e4c2c5" : "#442428"};
          color: ${light ? "#9b2c35" : "#fca5a5"};
        }
        button:disabled {
          opacity: 0.45;
          cursor: not-allowed;
        }
      </style>
      <section class="card" role="status" aria-live="polite">
        <div class="head">
          <div class="head-left">
            <span class="dot"></span>
            <strong class="title"></strong>
          </div>
          <span class="badge"></span>
        </div>
        <div class="body">
          <div class="flags" hidden></div>
          <div class="timing" hidden></div>
          <div class="preview">
            <div class="preview-label"></div>
            <p class="preview-text"></p>
          </div>
          <div class="hint" hidden></div>
          <select aria-label="Choose a response goal" data-act="goal" style="margin:6px 0;max-width:100%;font:inherit" hidden></select>
          <div class="actions">
            <button type="button" data-act="peek" hidden>Preview 10s</button>
            <button type="button" class="primary" data-act="replace">Replace draft</button>
            <button type="button" data-act="wait" hidden>Wait 15m</button>
            <button type="button" data-act="keep">Keep editing</button>
            <button type="button" class="override" data-act="override" hidden></button>
          </div>
        </div>
      </section>
    `;

    const titleEl = root.querySelector(".title");
    const badgeEl = root.querySelector(".badge");
    const flagsEl = root.querySelector(".flags");
    const timingEl = root.querySelector(".timing");
    const previewLabelEl = root.querySelector(".preview-label");
    const previewTextEl = root.querySelector(".preview-text");
    const hintEl = root.querySelector(".hint");
    const replaceBtn = root.querySelector('[data-act="replace"]');
    const waitBtn = root.querySelector('[data-act="wait"]');
    const keepBtn = root.querySelector('[data-act="keep"]');
    const overrideBtn = root.querySelector('[data-act="override"]');

    titleEl.textContent = headlineText;
    badgeEl.textContent = result.risky && holdSeconds > 0 ? `${holdSeconds}s hold` : result.risky ? "Wait advised" : "CGuard";

    if (!stealthMode && Array.isArray(result.flags) && result.flags.length > 0) {
      flagsEl.hidden = false;
      for (const f of result.flags.slice(0, 4)) {
        const span = document.createElement("span");
        span.className = `chip chip-${f.tone || "neutral"}`;
        span.textContent = stealthMode && f.code === "DIRECT_INSULT" ? "Tone check" : f.label;
        flagsEl.appendChild(span);
      }
    }

    if (result.timingAdvice) {
      timingEl.hidden = false;
      timingEl.textContent = stealthMode ? "Suggested timing: wait 15m or revisit later." : result.timingAdvice;
      waitBtn.hidden = false;
    } else if (result.risky) {
      waitBtn.hidden = false;
    }

    if (!stealthMode) {
      if (result.next) {
        previewLabelEl.textContent = result.suggestionLabel || "Suggested replacement";
        previewTextEl.textContent = result.next;
        replaceBtn.disabled = false;
      } else {
        previewLabelEl.textContent = "No safe replacement — nothing left after removing insult";
        previewTextEl.textContent = "Clear the draft and rewrite what you actually need, or wait before replying.";
        replaceBtn.disabled = true;
      }
    } else {
      replaceBtn.disabled = !result.next;
    }

    if (!stealthMode && result.hint) {
      hintEl.hidden = false;
      hintEl.textContent = result.hint;
    }

    if (result.risky) {
      overrideBtn.hidden = false;
      if (!stealthMode) el.classList.add(result.severity === "C3" ? "cguard-held" : "cguard-held-warn");
      st.state = "held";
    } else {
      st.state = "optional_suggestion";
    }

    current = {
      el,
      host,
      root,
      id,
      targetSig,
      result,
      blocked: Boolean(blocked),
      until,
      titleEl,
      badgeEl,
      overrideBtn,
    };

    document.body.appendChild(host);

    const isStillValid = () =>
      Boolean(
        current &&
          current.host === host &&
          el.isConnected &&
          getTargetSignature(el) === current.targetSig &&
          getTargetKey(el) === current.id
      );

    function positionAndTick() {
      if (!isStillValid() || !el.getClientRects().length) {
        closePanel();
        return;
      }
      const box = el.getBoundingClientRect();
      const composerWrap = el.closest('[data-qa="message_input"], .composer-box, .p-message_input, footer') || el;
      const wrapBox = composerWrap.getBoundingClientRect();
      const scopeBox = getComposerScope(el)?.getBoundingClientRect() || wrapBox;
      const width = Math.min(window.innerWidth - 24, Math.max(320, Math.min(Math.max(box.width, wrapBox.width), stealthMode ? 420 : 680)));
      host.style.width = `${width}px`;
      const anchorTop = Math.min(box.top, wrapBox.top);
      const above = anchorTop - host.offsetHeight - 10;
      if (above >= 8) {
        host.style.left = `${Math.max(12, Math.min(window.innerWidth - width - 12, wrapBox.left))}px`;
        host.style.top = `${above}px`;
      } else {
        host.style.left = `${Math.max(12, Math.min(window.innerWidth - width - 12, box.right - width))}px`;
        const below = Math.max(box.bottom, wrapBox.bottom, scopeBox.bottom) + 10;
        host.style.top = `${Math.min(below, Math.max(8, window.innerHeight - host.offsetHeight - 8))}px`;
      }

      if (current?.result.risky) {
        const secs = Math.ceil((current.until - Date.now()) / 1000);
        if (secs > 0) {
          overrideBtn.disabled = true;
          overrideBtn.textContent = `Hold ${secs}s`;
          badgeEl.textContent = `${secs}s hold`;
        } else {
          overrideBtn.disabled = false;
          overrideBtn.textContent = current.confirmId === current.id && current.confirmUntil > Date.now() ? "Confirm send raw" : "Override…";
          badgeEl.textContent = "Hold ready";
        }
      }
    }

    const goal = root.querySelector('[data-act="goal"]');
    goal.hidden = !result.risky;
    if (stealthMode) {
      const peek = root.querySelector('[data-act="peek"]');
      const preview = root.querySelector(".preview");
      current.mask = () => {
        clearTimeout(current.maskTimer);
        preview.hidden = goal.hidden = replaceBtn.hidden = timingEl.hidden = true;
        previewTextEl.textContent = previewLabelEl.textContent = "";
        peek.hidden = !current.result.next;
        peek.textContent = "Preview 10s";
      };
      current.mask();
      peek.onclick = () => {
        if (!isStillValid() || !current.result.next) return closePanel();
        if (!preview.hidden) return current.mask();
        previewTextEl.textContent = current.result.next;
        previewLabelEl.textContent = "Suggested phrasing";
        preview.hidden = replaceBtn.hidden = replaceBtn.disabled = false;
        peek.textContent = "Hide";
        current.maskTimer = setTimeout(current.mask, 10000);
      };
    }
    goal.add(new Option("Other ways to respond…",""));
    for (const [label,text] of [
      ["Esclarecer", "Quero entender melhor. O que aconteceu?"],
      ["Manter posição", "Entendi seu ponto. Continuo discordando da proposta."],
      ["Definir limite", "Não consigo assumir isso agora."],
      ["Levar ao privado", "Podemos conversar em particular sobre isso?"],
      ["Pedir tempo", "Preciso revisar o escopo antes de confirmar."],
      ["Clarify", "Can we walk through what happened?"],
      ["Hold my position", "I understand your point. I still disagree with the proposal."],
      ["Set a boundary", "I can’t take this on right now."],
      ["Revisar alcance", "Necesito revisar el alcance antes de confirmar."]
    ]) goal.add(new Option(label,text));
    goal.onchange = () => {
      if (stealthMode || !isStillValid()) return closePanel();
      if (!goal.value) return evaluateEditor(el,null);
      current.result = {...current.result,next:goal.value};
      previewLabelEl.textContent = "Alternative reply · replaces the entire draft";
      previewTextEl.textContent = goal.value;
      replaceBtn.disabled = false;
    };
    if (stealthMode) {
      const hidePreview = () => { if (current?.host === host) current.mask(); };
      window.addEventListener("blur",hidePreview);
      current.removePrivacyListener = () => window.removeEventListener("blur",hidePreview);
    }
    replaceBtn.addEventListener("click", () => {
      const activeResult = current?.result || result;
      if (replaceBtn.hidden || !activeResult.next || !isStillValid()) {
        closePanel();
        return;
      }
      st.state = "replacement_pending";
      el.focus();
      if (!isStillValid()) {
        closePanel();
        return;
      }
      const range = draftRange(el);
      if (range.cloneContents().querySelector("img,a,[contenteditable=false],b,strong,i,em,ul,ol,code,pre")) {
        titleEl.textContent = "Rich formatting detected — edit manually to keep links/formatting";
        st.state = activeResult.risky ? "held" : "optional_suggestion";
        return;
      }
      const mailBoundary = mail && el.querySelector(".gmail_signature, .gmail_quote, .gmail_extra, [data-smartmail='gmail_signature']");
      let ok = false;
      if (mailBoundary) {
        try {
          range.deleteContents();
          const block = document.createElement("div");
          block.textContent = activeResult.next;
          el.insertBefore(block, mailBoundary);
          el.dispatchEvent(new InputEvent("input", { bubbles: true, inputType: "insertText", data: activeResult.next }));
          ok = readDraftText(el) === activeResult.next.trim();
        } catch {
          ok = false;
        }
      } else {
        const sel = window.getSelection();
        sel.removeAllRanges();
        sel.addRange(range);
        try {
          ok = document.execCommand("insertText", false, activeResult.next);
        } catch {
          ok = false;
        }
        if (!ok || readDraftText(el) !== activeResult.next.trim()) {
          sel.collapseToEnd();
          ok = false;
        }
      }
      if (!ok) {
        titleEl.textContent = "Couldn’t replace safely — edit manually";
        st.state = activeResult.risky ? "held" : "optional_suggestion";
        return;
      }
      // Leave draft UNSENT — user always decides when to send
      st.override = null;
      st.state = "editing";
      closePanel();
    });

    waitBtn.addEventListener("click", () => {
      if (!isStillValid()) {
        closePanel();
        return;
      }
      st.state = "waiting";
      st.override = null;
      if (window.CGuardBridge?.saveWaitReminder) {
        window.CGuardBridge.saveWaitReminder(stealthMode ? "Reminder" : meta.roomTitle || hostName, 15);
      }
      titleEl.textContent = stealthMode ? "Reminder saved (15m)" : "Wait reminder saved (15m) — draft left unsent";
      waitBtn.disabled = true;
      waitBtn.textContent = "Saved (15m)";
      setTimeout(() => {
        if (current && current.host === host) closePanel();
      }, 900);
    });

    keepBtn.addEventListener("click", () => {
      // Closing panel NEVER authorizes sending a risky draft
      st.override = null;
      closePanel();
      if (el.isConnected) el.focus();
    });

    overrideBtn.addEventListener("click", () => {
      const activeUntil = current?.until ?? until;
      if (!isStillValid() || Date.now() < activeUntil) return;
      if (current.confirmId !== current.id || current.confirmRevision !== st.revision || !(current.confirmUntil > Date.now())) {
        current.confirmId = current.id;
        current.confirmRevision = st.revision;
        current.confirmUntil = Date.now() + 8000;
        overrideBtn.textContent = "Confirm send raw";
        return;
      }
      st.override = { id: current.id, targetSig: current.targetSig, expires: Date.now() + 8_000 };
      st.state = "one_time_override";
      closePanel();
      if (el.isConnected) el.focus();
    });

    positionTimer = setInterval(positionAndTick, 150);
    positionAndTick();
  }

  function evaluateEditor(el, sendEvent) {
    if (!el || paused || isExcludedEditor(el)) return;
    const draft = readDraftText(el);
    const fullEditorText = (el.innerText || el.textContent || "").replace(/\u200b/g, "").trim();
    lastCheckAt = Date.now();
    const st = getComposerState(el);

    if (!draft && !fullEditorText) {
      st.state = "idle";
      st.override = null;
      if (current && current.el === el) closePanel();
      return;
    }

    const meta = getComposerMeta(el);
    const recentMsgs = readRecentContext(el);

    // 1. Outgoing Confidentiality Check (12C) — highest priority, masked, scans full editor text
    if (Safeguards && fullEditorText) {
      const conf = Safeguards.scanOutgoingConfidentiality(fullEditorText, { attachmentCount: mail ? (getComposerScope(el)?.querySelectorAll('[aria-label*="Remove attachment"], .vI').length || 0) : 1 });
      if (conf.blocked) {
        const confResult = {
          risky: true,
          action: "hold",
          severity: "C3",
          holdSeconds: 5,
          next: null,
          suggestionLabel: "Confidentiality check (masked)",
          flags: conf.findings.map((f) => ({ code: f.code, label: f.label, tone: "danger" })),
          timingAdvice: conf.findings[0].maskedExplanation,
          hint: "Remove the secret or credential before sending.",
        };
        if (sendEvent) {
          sendEvent.preventDefault();
          sendEvent.stopImmediatePropagation();
          showPanel(el, confResult, true);
          return;
        }
        showPanel(el, confResult, false);
        return;
      }
    }

    if (!draft) {
      st.state = "idle";
      st.override = null;
      if (current && current.el === el) closePanel();
      return;
    }

    // 2. Core deterministic review + Group/Gmail safeguards
    let result = review(draft, {
      windowMessages: recentMsgs,
      recentSentCount: recentSentCountForRoom(meta.roomId),
      audienceLabel: meta.audienceLabel,
    });

    if (Safeguards) {
      const sc = getComposerScope(el);
      const channelBroadcast = Boolean(sc?.querySelector('input[type="checkbox"][data-qa="broadcast_checkbox"]:checked, input[data-cguard-broadcast]:checked'));
      const hasExternalGuest = Boolean(document.querySelector('[data-qa="external_guest_badge"], [data-cguard-external="true"]'));
      const grpAlerts = Safeguards.evaluateGroupSafeguards(draft, {
        isGroup: isSlack && !meta.isApp,
        isPublicThread: meta.isThread,
        channelBroadcast,
        hasExternalGuest,
      });

      const gmailDef = mail && /\b(completely unfair|nobody on your team read|your fault)\b/i.test(draft)
        ? Safeguards.buildConflictGuidance({ incomingText: "migration milestones frustrated", draft })
        : null;

      if (!result && (grpAlerts.length > 0 || gmailDef)) {
        const primary = grpAlerts[0];
        result = {
          risky: true,
          action: "hold",
          severity: "C2",
          holdSeconds: 5,
          next: gmailDef ? gmailDef.draft : primary?.neutralPublicDraft || null,
          suggestionLabel: gmailDef ? "Reformulated (Executive · your voice)" : "Neutral public alternative",
          flags: [
            ...(primary ? [{ code: primary.code, label: primary.badge, tone: "warn" }] : []),
            ...(gmailDef ? [{ code: "DEFENSIVE_EMAIL", label: "Defensive / Escalation", tone: "danger" }] : []),
            ...(meta.audienceLabel ? [{ code: "AUDIENCE", label: meta.audienceLabel, tone: "neutral" }] : []),
          ],
          timingAdvice: gmailDef
            ? "Suggested timing: wait 30m before emailing."
            : primary?.explanation || "Review destination before sending.",
          hint: primary?.privateCoachingDraft ? `Private DM alternative: ${primary.privateCoachingDraft}` : null,
        };
      } else if (result && (grpAlerts.length > 0 || gmailDef)) {
        const hasHoldAlert = grpAlerts.some((a) => a.severity === "C2" || a.severity === "C3") || Boolean(gmailDef);
        const primary = grpAlerts[0];
        result = {
          ...result,
          risky: result.risky || hasHoldAlert,
          action: result.risky || hasHoldAlert ? "hold" : result.action,
          severity: result.severity === "C3" ? "C3" : hasHoldAlert ? "C2" : result.severity,
          holdSeconds: hasHoldAlert ? Math.max(result.holdSeconds || 0, 5) : result.holdSeconds,
          next: result.next || (gmailDef ? gmailDef.draft : primary?.neutralPublicDraft || null),
          flags: [...grpAlerts.map((a) => ({ code: a.code, label: a.badge, tone: "warn" })), ...(result.flags || [])].slice(0, 4),
        };
      }
    }

    if (Questions && !result?.risky && !result?.next && recentMsgs.at(-1)?.who === "them") {
      const advice = Questions.evaluateBrevityAndRapport(draft, {
        incomingText: recentMsgs.at(-1).text, isBot: meta.isApp, isPublicThread: meta.isThread,
      });
      if (advice.alternative) {
        const approval = advice.action === "check_intent";
        result = {risky:approval, action:approval?"hold":"suggest", severity:approval?"C2":"C1",
          holdSeconds:approval?3:0, next:advice.alternative, suggestionLabel:advice.reason,
          flags:[{code:"INTENT",label:advice.question || "Check tone",tone:"warn"}]};
      }
    }

    // Only the opt-in bridge sees draft text. A result never dispatches a send.
    if (bridgeReview && !result?.risky && draft.length >= 15) {
      const key = JSON.stringify([reviewEpoch, st.revision, getTargetKey(el)]);
      if (st.check?.key !== key) {
        const check = st.check = { key, pending: true };
        clearTimeout(st.checkTimer);
        st.checkTimer = setTimeout(async () => {
          if (paused || !bridgeReview || !el.isConnected || st.check !== check || key !== JSON.stringify([reviewEpoch, st.revision, getTargetKey(el)])) return;
          try {
            const response = await chrome.runtime.sendMessage({type:"BRIDGE_FETCH", path:"/v1/evaluate", method:"POST",
              body:{conversation:{platform:mail?"other":isSlack?"slack":isWhatsApp?"whatsapp":"telegram",
                conversationId:crypto.randomUUID(), title:"Web draft", kind:"dm", keyStrength:"title", participantNames:[]},
                draft, window:[], hasAttachment:false, isSendIntent:false, useLLM:true}});
            if (response?.ok && response.authenticated) check.decision = response.data;
          } catch { /* Worker unavailable: retain synchronous local rules. */ }
          finally {
            check.pending = false;
            if (el.isConnected && !paused && bridgeReview && st.check === check &&
                key === JSON.stringify([reviewEpoch, st.revision, getTargetKey(el)])) {
              if (check.notice) check.notice.remove();
              evaluateEditor(el, null);
            }
          }
        }, sendEvent ? 0 : 300);
      }
      const check = st.check;
      if (check.pending && sendEvent) {
        sendEvent.preventDefault();
        sendEvent.stopImmediatePropagation();
        if (!check.notice) {
          const notice = check.notice = document.createElement("div");
          notice.setAttribute("role", "status");
          notice.style.cssText = "position:fixed;bottom:16px;right:16px;z-index:2147483647;background:#25262a;color:white;padding:12px;border-radius:12px";
          notice.textContent = "CGuard · Checking draft… Send again after review";
          document.body.append(notice);
          setTimeout(() => notice.remove(), 4000);
        }
        return;
      }
      if (["intercept_panel","intercept_hard_c3","hold_burst_newline","offer_wait_decision"].includes(check.decision?.action)) {
        result = {risky:true, action:"hold", severity:"C2", holdSeconds:5, next:null,
          flags:[{code:"BRIDGE",label:"Review before sending",tone:"danger"}]};
      }
    }
    const keyNow = getTargetKey(el);
    const sigNow = getTargetSignature(el);
    if (sendEvent && sendEvent.type === "click" && st.allowedPointer) {
      const ap = st.allowedPointer;
      st.allowedPointer = null;
      if (ap.id === keyNow && ap.targetSig === sigNow && ap.expires > Date.now()) {
        // Paired click right after an already-approved pointerdown on the same Send button:
        // do NOT double-count burst sends or re-block after consuming one-time override.
        return;
      }
    }
    if (!result) {
      st.state = "editing";
      if (sendEvent) {
        recordConfirmedSend(el);
        st.override = null;
        if (sendEvent.type === "pointerdown") {
          st.allowedPointer = { id: keyNow, targetSig: sigNow, expires: Date.now() + 500 };
        }
      }
      if (current && current.el === el) closePanel();
      return;
    }

    if (sendEvent) {
      if (!result.risky) {
        // Optional suggestions (like English edits or task frustration polish) never block Enter
        recordConfirmedSend(el);
        if (sendEvent.type === "pointerdown") {
          st.allowedPointer = { id: keyNow, targetSig: sigNow, expires: Date.now() + 500 };
        }
        if (current && current.el === el) closePanel();
        return;
      }
      const ov = st.override;
      st.override = null; // Consume or discard immediately
      if (ov && ov.id === keyNow && ov.targetSig === sigNow && ov.expires > Date.now()) {
        recordConfirmedSend(el);
        if (sendEvent.type === "pointerdown") {
          st.allowedPointer = { id: keyNow, targetSig: sigNow, expires: Date.now() + 500 };
        }
        if (current && current.el === el) closePanel();
        return;
      }
      st.allowedPointer = null;
      sendEvent.preventDefault();
      sendEvent.stopImmediatePropagation();
      showPanel(el, result, true);
      return;
    }

    showPanel(el, result, false);
  }

  function isSendButton(target) {
    if (!target || !target.closest) return null;
    const btn = target.closest(
      'button, [role="button"], [data-qa="texty_send_button"], .c-wysiwyg_container__button--send, [data-icon="send"], .btn-send, .send'
    );
    if (!btn) return null;
    if (btn.matches('[data-qa="texty_send_button"], .c-wysiwyg_container__button--send, [data-icon="send"], .btn-send, .send')) {
      return btn;
    }
    if (btn.querySelector('[data-icon="send"]')) return btn;
    const label = (
      btn.getAttribute("aria-label") ||
      btn.dataset?.tooltip ||
      btn.title ||
      btn.innerText ||
      ""
    ).trim();
    if (/^(send|send message|enviar|enviar mensagem)(?:$|\s*\()/i.test(label)) return btn;
    return null;
  }

  function findEditorForSendButton(btn) {
    const fields = [...document.querySelectorAll(selector)].filter(
      (el) => !isExcludedEditor(el) && el.getClientRects().length > 0
    );
    const inSameScope = fields.find((el) => {
      const sc = getComposerScope(el);
      return sc && sc.contains(btn);
    });
    if (inSameScope) return inSameScope;
    if (!mail && fields.length === 1) return fields[0];
    return null;
  }

  function closeQuestionBar() {
    if (questionHost) {
      questionHost.cleanup?.();
      questionHost.remove();
      questionHost = null;
    }
  }

  function renderQuestionAndQuickReplyBar(el) {
    if (stealthMode || !Questions || !el || paused || current || readDraftText(el)) {
      closeQuestionBar();
      return;
    }
    const sc = getComposerScope(el);
    const container = mail ? (el.closest(".if, .nH.bkK, [data-thread-id]") || sc) :
      sc?.closest('[data-qa="threads_flexpane"], [data-qa="message_pane"], #main, .MiddleColumn, #column-center') || document;
    if (isExcludedEditor(el)) return closeQuestionBar();
    const target = getTargetSignature(el);
    const meta = getComposerMeta(el);
    const valid = () => !paused && !current && el.isConnected && !isExcludedEditor(el) &&
      getTargetSignature(el) === target && !readDraftText(el);
    const rawNodes = [...container.querySelectorAll('[data-qa="message-text"], .p-rich_text_section, .message-in .selectable-text, .message-out .selectable-text, .Message .text-content, .bubble .message, .a3s')]
      .filter(n => !el.contains(n) && !n.closest('[contenteditable=true], .gmail_quote') &&
        !n.parentElement?.closest('[data-qa="message-text"]') && n.getClientRects().length &&
        (!isSlack || Boolean(n.closest('[data-qa="threads_flexpane"], .p-threads_flexpane, [data-cguard-scope="thread"]')) === meta.isThread))
      .slice(-60);
    const msgs = rawNodes.map((n, i) => ({
      id: n.getAttribute("data-msg-id") || "m-"+i,
      node: n, conversationId: target,
      sender: n.getAttribute("data-sender") || n.closest('[data-qa="message_container"], .Message')?.querySelector('[data-qa="message_sender_name"], .sender-title')?.textContent || "Participant",
      text: (n.textContent || "").trim().slice(0,2000),
      isQuoteDuplicate: n.getAttribute("data-quote-duplicate") === "true",
      who: n.closest(".message-out, .own, .is-out, [data-is-self=true]") ? "me" : "them",
      isDM: Boolean(el.closest('[data-chat-type="private"], [data-chat-type="dm"]')),
    })).filter(m => m.text);

    const choice = q => {
      const node = msgs.find(m => m.id === q.sourceMessageId)?.node;
      if (!questionChoices.has(node)) questionChoices.set(node, new Map());
      const states = questionChoices.get(node);
      const key = JSON.stringify([target, q.partIndex, q.originalMessage]);
      return {state:states.get(key), set:value=>states.set(key,value)};
    };
    const aliases = selfAliases.split(",").map(a=>a.trim()).filter(Boolean);
    const qs = Questions.extractQuestions(msgs, { names: aliases.filter(a=>!a.startsWith("@")), handles: aliases.filter(a=>a.startsWith("@")) })
      .filter(q=>choice(q).state !== "done");
    const forMe = qs.filter((q) => q.bucket === "for_me");
    const lastIncoming = [...msgs].reverse().find((m) => m.who !== "me");
    const quickReplies = lastIncoming ? Questions.suggestQuickReplies(lastIncoming.text) : [];

    if (qs.length === 0 && quickReplies.length === 0 && !isSlack && !isWhatsApp && !isTelegram && !mail) {
      closeQuestionBar();
      return;
    }

    closeQuestionBar();
    const box = el.getBoundingClientRect();
    if (!box.width) return;

    const host = document.createElement("div");
    host.id = "cguard-qbar";
    const root = host.attachShadow({ mode: "open" });
    root.innerHTML = `
      <style>
        :host { all: initial; position: fixed; z-index: 2147483640; font-family: -apple-system, BlinkMacSystemFont, system-ui, sans-serif; font-size: 12px; color: #ececef; }
        .row { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
        .pill { background: #18191e; border: 1px solid #343640; color: #e4e4e7; border-radius: 999px; padding: 4px 10px; cursor: pointer; font-size: 11.5px; }
        .pill.q { border-color: #4b5563; font-weight: 600; }
        .drawer { position:absolute; bottom:100%; max-height: min(48vh,380px); overflow:auto; max-width:calc(100vw - 50px); overflow-wrap:anywhere; margin-bottom: 6px; background: #141518; border: 1px solid #3a3b42; border-radius: 10px; padding: 10px; width: 380px; box-shadow: 0 12px 30px rgba(0,0,0,0.4); }
        .qitem { padding: 6px 8px; border-radius: 7px; background: #1b1c22; margin-top: 6px; border: 1px solid #2a2c35; }
        .qmeta { font-size: 10.5px; color: #9b9ca6; margin-bottom: 3px; }
        .qbtns { display: flex; flex-wrap:wrap; gap: 6px; margin-top: 6px; }
        button { font: inherit; background: #23252d; color: #ececef; border: 1px solid #343640; border-radius: 6px; padding: 3px 8px; cursor: pointer; font-size: 11px; }
        button.primary { background: #f4f4f5; color: #111215; border-color: transparent; font-weight: 600; }
      </style>
      <div class="drawer" hidden></div>
      <div class="row"></div>
    `;
    const row = root.querySelector(".row");
    const drawer = root.querySelector(".drawer");

    function insertSafeUnsent(text) {
      if (!valid()) return closeQuestionBar();
      el.focus();
      if (!valid() || document.activeElement !== el) return;
      const inserted = document.execCommand("insertText", false, text);
      closeQuestionBar();
      return inserted;
    }

    if (qs.length > 0) {
      const qBtn = document.createElement("button");
      qBtn.className = "pill q";
      qBtn.setAttribute("data-act", "open-questions");
      qBtn.textContent = `${forMe.length} for you · ${qs.length} open`;
      qBtn.addEventListener("click", () => {
        drawer.hidden = !drawer.hidden;
        if (!drawer.hidden) {
          drawer.innerHTML = `<div style="font-weight:600;font-size:12px;">Questions (${forMe.length} for you · ${qs.length} open)</div>`;
          const ordered = [...forMe, ...qs.filter(x => x.bucket !== "for_me")];
          ordered.sort((a,b)=>Number(choice(a).state === "later")-Number(choice(b).state === "later"));
          for (const q of ordered) {
            const ctxDraft = Questions.draftFromContext(q, msgs);
            const item = document.createElement("div");
            item.className = "qitem";
            const source = msgs.find(m => m.id === q.sourceMessageId);
            const label = document.createElement("div");
            label.className = "qmeta";
            label.textContent = q.sender + " · " + q.relevance;
            const excerpt = document.createElement("div");
            excerpt.textContent = q.text;
            const preview = document.createElement("p");
            preview.textContent = ctxDraft.draft;
            const actions = document.createElement("div");
            actions.className = "qbtns";
            const action = (name, text, fn) => {
              const btn = document.createElement("button");
              btn.dataset.qact = name;
              btn.textContent = text;
              btn.onclick = () => {
                if (!valid() || !source?.node.isConnected || source.node.textContent.trim().slice(0,2000) !== source.text) return closeQuestionBar();
                fn();
              };
              actions.append(btn);
            };
            if (q.bucket !== "outgoing") action("draft","Draft from context",()=>insertSafeUnsent(ctxDraft.draft));
            action("own","Write my own",()=>{el.focus(); closeQuestionBar();});
            action("source","Source",()=>source.node.scrollIntoView({block:"center"}));
            action("later","Later",()=>{choice(q).set("later"); drawer.append(item);drawer.scrollTop=0;});
            action("done","Done",()=>{choice(q).set("done"); renderQuestionAndQuickReplyBar(el); questionHost?.shadowRoot.querySelector('[data-act="open-questions"]')?.click();});
            item.append(label,excerpt,preview,actions);
            drawer.appendChild(item);
          }
        }
      });
      row.appendChild(qBtn);
    }

    const start = document.createElement("button");
    start.className = "pill";
    start.textContent = "Compose…";
    start.onclick = () => {
      if (!valid()) return closeQuestionBar();
      drawer.replaceChildren();
      drawer.hidden = false;
      for (const [intent, phrase] of [
        ["Retomar", "Conseguiu avançar nisso? Tem algo travando?"],
        ["Pedir ajuda", "Consegue me dar uma mão com uma coisa?"],
        ["Esclarecer", "Quero entender melhor. O que aconteceu?"],
        ["Discordar", "Vejo de outro jeito. Podemos comparar as opções?"],
        ["Manter limite", "Entendi seu ponto. Ainda assim, não consigo assumir isso."],
        ["Negociar prazo", "Antes de fechar o prazo, preciso revisar o escopo."],
        ["Reparar", "Falei de um jeito atravessado, foi mal. Vamos voltar ao ponto?"],
        ["Conversar por voz", "Acho melhor falar por ligação. Pode ser?"],
        ["Follow up", "Any progress on this? Anything blocking you?"],
        ["Push back", "I see it differently. Can we go through the trade-offs?"],
        ["Buy time", "I need to check the scope before committing."],
        ["Aclarar", "¿Podemos revisar el alcance antes de confirmar?"]
      ]) {
        const option = document.createElement("button");
        option.className = "qitem";
        option.textContent = intent+" · "+phrase;
        option.onclick = () => insertSafeUnsent(phrase);
        drawer.append(option);
      }
    };
    row.append(start);
    const preferred = replyPreferences.get(el);
    if (preferred?.target === target) quickReplies.sort((a,b)=>Number(b.text === preferred.text)-Number(a.text === preferred.text));
    for (const qr of quickReplies.slice(0, 3)) {
      const btn = document.createElement("button");
      btn.className = "pill";
      btn.setAttribute("data-act", "quick-reply");
      btn.textContent = qr.createsObligation ? `${qr.text} · follow-up` : qr.text;
      btn.addEventListener("click", () => {
        if (insertSafeUnsent(qr.text) && !qr.requiresUserTruth && !qr.createsObligation)
          replyPreferences.set(el, {target, text:qr.text});
      });
      row.appendChild(btn);
    }

    document.body.appendChild(host);
    questionHost = host;
    function positionBar() {
      if (!valid()) return closeQuestionBar();
      const anchor = el.closest('[data-qa="message_input"], .p-message_input, footer, .Composer, .input-message-container') || el;
      const rect = anchor.getBoundingClientRect();
      const top = Math.min(innerHeight - 8, rect.top) - host.offsetHeight - 10;
      host.style.left = Math.max(10, Math.min(innerWidth-420,rect.left))+"px";
      host.style.top = Math.max(8,top)+"px";
      drawer.style.maxHeight = Math.min(380, Math.max(60,top - 42))+"px";
      if (top < 100) {
        drawer.style.bottom = "auto";
        drawer.style.top = "100%";
        drawer.style.maxHeight = Math.max(60,innerHeight - rect.bottom - 80)+"px";
        host.style.top = Math.min(innerHeight-50,rect.bottom+6)+"px";
      } else {
        drawer.style.removeProperty("bottom");
        drawer.style.removeProperty("top");
      }
    }
    positionBar();
    const timer = setInterval(positionBar, 500);
    host.cleanup = () => clearInterval(timer);
  }

  window.addEventListener(
    "focusin",
    (e) => {
      const el = findEditorFromNode(e.target);
      if (el && !readDraftText(el)) renderQuestionAndQuickReplyBar(el);
      else if (e.target !== questionHost) closeQuestionBar();
    },
    true
  );

  // Synchronous capture-phase listeners — NEVER wait on debounce or network!
  // Updates the existing Shadow DOM panel smoothly in place (zero flicker per letter).
  window.addEventListener(
    "input",
    (e) => {
      const el = findEditorFromNode(e.target);
      if (!el || e.isComposing) return;
      closeQuestionBar();
      const st = getComposerState(el);
      st.revision += 1;
      st.override = null; // Any edit immediately invalidates any prior override
      evaluateEditor(el, null);
    },
    true
  );

  window.addEventListener(
    "compositionend",
    (e) => {
      const el = findEditorFromNode(e.target);
      if (!el) return;
      evaluateEditor(el, null);
    },
    true
  );

  window.addEventListener(
    "keydown",
    (e) => {
      if (e.key === "Escape" && current) {
        // Closing via Escape NEVER authorizes sending
        const st = getComposerState(current.el);
        st.override = null;
        closePanel();
        return;
      }
      if (!sendKey(e, mail)) return;
      const el = findEditorFromNode(e.target) || findEditorFromNode(document.activeElement);
      if (!el) return;
      evaluateEditor(el, e);
    },
    true
  );

  function handleSendPointerOrClick(e) {
    const btn = isSendButton(e.target);
    if (!btn) return;
    const el = findEditorForSendButton(btn);
    if (!el) return;
    evaluateEditor(el, e);
  }

  window.addEventListener("pointerdown", handleSendPointerOrClick, true);
  window.addEventListener("click", handleSendPointerOrClick, true);

  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState !== "visible") return;
    try {
      if (chrome?.runtime?.sendMessage) {
        chrome.runtime.sendMessage({ type: "BRIDGE_FETCH", path: "/v1/health", method: "GET" }, () => {
          void chrome.runtime.lastError;
        });
      }
    } catch {}
  });

  // Popup status query support
  try {
    if (chrome?.runtime?.onMessage?.addListener) {
      chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
        if (!msg || msg.type !== "GET_TAB_STATUS") return false;
        const fields = [...document.querySelectorAll(selector)].filter(
          (el) => !isExcludedEditor(el) && el.getClientRects().length > 0
        );
        const activeEl = findEditorFromNode(document.activeElement) || fields[0] || null;
        const meta = activeEl ? getComposerMeta(activeEl) : null;
        sendResponse({
          ok: true,
          site: hostName,
          editorFound: fields.length > 0,
          composerCount: fields.length,
          roomTitle: stealthMode ? "" : meta?.roomTitle || "",
          protectionState: paused ? "Paused" : fields.length > 0 ? "Composer detected · Send unverified" : "Waiting for composer",
          stealthMode,
          paused,
          lastCheckAt,
        });
        return true;
      });
    }
  } catch {}
})();
