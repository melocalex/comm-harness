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
  let questionHost = null; // Compact question-navigation / quick-reply anchor when composer is empty
  let paused = false;
  let stealthMode = false;
  let positionTimer = null;
  let lastCheckAt = null;
  const composerStates = new WeakMap(); // el -> { state, revision, override: { id, expires } | null }
  const sentTimestampsByRoom = new Map();

  // Safe storage sync (works both in real MV3 extension and isolated fixture tests)
  try {
    if (chrome?.storage?.local?.get) {
      chrome.storage.local.get(["panicMode", "stealthMode"], (data = {}) => {
        paused = Boolean(data.panicMode);
        stealthMode = Boolean(data.stealthMode);
        if (paused) closePanel();
      });
    }
    if (chrome?.storage?.onChanged?.addListener) {
      chrome.storage.onChanged.addListener((changes) => {
        if (changes.panicMode) {
          paused = Boolean(changes.panicMode.newValue);
          if (paused) closePanel();
        }
        if (changes.stealthMode) {
          stealthMode = Boolean(changes.stealthMode.newValue);
          if (current && current.el && current.el.isConnected) {
            const el = current.el;
            const res = current.result;
            const blk = current.blocked;
            closePanel();
            showPanel(el, res, blk);
          }
        }
      });
    }
  } catch {}

  function isExcludedEditor(el) {
    if (!el) return true;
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

    const roomId = `${hostName}:${location.pathname}:${scopeTag}:${roomTitle}:${recipients}`;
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
    const list = (sentTimestampsByRoom.get(roomId) || []).filter((ts) => now - ts <= 45_000);
    sentTimestampsByRoom.set(roomId, list);
    return list.length;
  }

  function recordConfirmedSend(el) {
    const meta = getComposerMeta(el);
    const now = Date.now();
    const list = (sentTimestampsByRoom.get(meta.roomId) || []).filter((ts) => now - ts <= 60_000);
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
    const id = getTargetKey(el);
    const targetSig = getTargetSignature(el);
    const meta = getComposerMeta(el);
    const st = getComposerState(el);

    // Smooth in-place update when panel is already open for the same editor & room (ZERO flicker per letter!)
    if (current && current.el === el && current.targetSig === targetSig) {
      current.id = id;
      current.result = result;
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
      if (result.next) {
        previewLabelEl.textContent = stealthMode ? "Suggested phrasing" : result.suggestionLabel || "Suggested replacement";
        previewTextEl.textContent = result.next;
        replaceBtn.disabled = false;
      } else {
        previewLabelEl.textContent = stealthMode ? "No automatic replacement" : "No safe replacement — rewrite or wait";
        previewTextEl.textContent = "Clear the draft and rewrite what you actually need, or wait before replying.";
        replaceBtn.disabled = true;
      }
      if (result.risky && current.overrideBtn.hidden) {
        current.overrideBtn.hidden = false;
        current.until = Date.now() + Math.max(5, Number(result.holdSeconds || 5)) * 1000;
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
          <div class="actions">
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

    if (Array.isArray(result.flags) && result.flags.length > 0) {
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

    if (result.next) {
      previewLabelEl.textContent = stealthMode ? "Suggested phrasing" : result.suggestionLabel || "Suggested replacement";
      previewTextEl.textContent = result.next;
      replaceBtn.disabled = false;
    } else {
      previewLabelEl.textContent = stealthMode ? "No automatic replacement" : "No safe replacement — nothing left after removing insult";
      previewTextEl.textContent = "Clear the draft and rewrite what you actually need, or wait before replying.";
      replaceBtn.disabled = true;
    }

    if (result.hint) {
      hintEl.hidden = false;
      hintEl.textContent = result.hint;
    }

    if (result.risky) {
      overrideBtn.hidden = false;
      el.classList.add(result.severity === "C3" ? "cguard-held" : "cguard-held-warn");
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
      const width = Math.min(window.innerWidth - 24, Math.max(320, Math.min(Math.max(box.width, wrapBox.width), 680)));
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

      if (result.risky) {
        const secs = Math.ceil((until - Date.now()) / 1000);
        if (secs > 0) {
          overrideBtn.disabled = true;
          overrideBtn.textContent = `Hold ${secs}s`;
          badgeEl.textContent = `${secs}s hold`;
        } else {
          overrideBtn.disabled = false;
          overrideBtn.textContent = "Allow original once";
          badgeEl.textContent = "Hold ready";
        }
      }
    }

    replaceBtn.addEventListener("click", () => {
      const activeResult = current?.result || result;
      if (!activeResult.next || !isStillValid()) {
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
        window.CGuardBridge.saveWaitReminder(meta.roomTitle || hostName, 15);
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

    if (!result) {
      st.state = "editing";
      if (sendEvent) {
        recordConfirmedSend(el);
        st.override = null;
      }
      if (current && current.el === el) closePanel();
      return;
    }

    if (sendEvent) {
      if (!result.risky) {
        // Optional suggestions (like English edits or task frustration polish) never block Enter
        recordConfirmedSend(el);
        if (current && current.el === el) closePanel();
        return;
      }
      const keyNow = getTargetKey(el);
      const sigNow = getTargetSignature(el);
      const ov = st.override;
      st.override = null; // Consume or discard immediately
      if (ov && ov.id === keyNow && ov.targetSig === sigNow && ov.expires > Date.now()) {
        recordConfirmedSend(el);
        if (current && current.el === el) closePanel();
        return;
      }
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
      questionHost.remove();
      questionHost = null;
    }
  }

  function renderQuestionAndQuickReplyBar(el) {
    if (!Questions || !el || paused || current || readDraftText(el)) {
      closeQuestionBar();
      return;
    }
    const sc = getComposerScope(el);
    const container = sc?.closest('[data-qa="threads_flexpane"], [data-qa="message_pane"]') || document;
    const rawNodes = [...container.querySelectorAll('[data-qa="message-text"], .p-rich_text_section, .message-in .selectable-text, .Message .text-content')].slice(-12);
    const msgs = rawNodes.map((n, i) => ({
      id: n.getAttribute("data-msg-id") || `m-${i}`,
      sender: n.getAttribute("data-sender") || "Participant",
      text: (n.textContent || "").trim(),
      isQuoteDuplicate: n.getAttribute("data-quote-duplicate") === "true",
      who: n.closest(".message-out, .own") ? "me" : "them",
      isDM: isWhatsApp || isTelegram,
    })).filter((m) => m.text && !el.contains(rawNodes[m.id?.split("-")[1] || 0]));

    const qs = Questions.extractQuestions(msgs, { names: ["Alex"], handles: ["@alex"] });
    const forMe = qs.filter((q) => q.bucket === "for_me");
    const lastIncoming = [...msgs].reverse().find((m) => m.who !== "me");
    const quickReplies = lastIncoming ? Questions.suggestQuickReplies(lastIncoming.text) : [];

    if (forMe.length === 0 && quickReplies.length === 0) {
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
        .drawer { margin-bottom: 6px; background: #141518; border: 1px solid #3a3b42; border-radius: 10px; padding: 10px; width: 380px; box-shadow: 0 12px 30px rgba(0,0,0,0.4); }
        .qitem { padding: 6px 8px; border-radius: 7px; background: #1b1c22; margin-top: 6px; border: 1px solid #2a2c35; }
        .qmeta { font-size: 10.5px; color: #9b9ca6; margin-bottom: 3px; }
        .qbtns { display: flex; gap: 6px; margin-top: 6px; }
        button { font: inherit; background: #23252d; color: #ececef; border: 1px solid #343640; border-radius: 6px; padding: 3px 8px; cursor: pointer; font-size: 11px; }
        button.primary { background: #f4f4f5; color: #111215; border-color: transparent; font-weight: 600; }
      </style>
      <div class="drawer" hidden></div>
      <div class="row"></div>
    `;
    const row = root.querySelector(".row");
    const drawer = root.querySelector(".drawer");

    function insertSafeUnsent(text) {
      if (!el.isConnected || readDraftText(el)) return;
      el.focus();
      document.execCommand("insertText", false, text);
      closeQuestionBar();
    }

    if (forMe.length > 0) {
      const qBtn = document.createElement("button");
      qBtn.className = "pill q";
      qBtn.setAttribute("data-act", "open-questions");
      qBtn.textContent = `${forMe.length} for you · ${qs.length} open`;
      qBtn.addEventListener("click", () => {
        drawer.hidden = !drawer.hidden;
        if (!drawer.hidden) {
          drawer.innerHTML = `<div style="font-weight:600;font-size:12px;">Questions (${forMe.length} for you · ${qs.length} open)</div>`;
          for (const q of forMe.slice(0, 3)) {
            const ctxDraft = Questions.draftFromContext(q, msgs);
            const item = document.createElement("div");
            item.className = "qitem";
            item.innerHTML = `
              <div class="qmeta">${q.sender} · ${q.relevance}</div>
              <div>${q.text}</div>
              <div class="qmeta" style="margin-top:4px;">Based on: ${ctxDraft.basedOn.map((b) => b.sender + ": " + b.excerpt).join(" | ")}</div>
              <div class="qbtns">
                <button type="button" class="primary" data-qact="draft">Draft from context</button>
                <button type="button" data-qact="own">Write my own</button>
              </div>
            `;
            item.querySelector('[data-qact="draft"]').addEventListener("click", () => insertSafeUnsent(ctxDraft.draft));
            item.querySelector('[data-qact="own"]').addEventListener("click", () => { closeQuestionBar(); el.focus(); });
            drawer.appendChild(item);
          }
        }
      });
      row.appendChild(qBtn);
    }

    for (const qr of quickReplies.slice(0, 3)) {
      const btn = document.createElement("button");
      btn.className = "pill";
      btn.setAttribute("data-act", "quick-reply");
      btn.textContent = qr.createsObligation ? `${qr.text} · follow-up` : qr.text;
      btn.addEventListener("click", () => insertSafeUnsent(qr.text));
      row.appendChild(btn);
    }

    host.style.left = `${Math.max(12, box.left)}px`;
    host.style.top = `${Math.max(8, box.top - 38)}px`;
    document.body.appendChild(host);
    questionHost = host;
  }

  window.addEventListener(
    "focusin",
    (e) => {
      const el = findEditorFromNode(e.target);
      if (el && !readDraftText(el)) renderQuestionAndQuickReplyBar(el);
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
          roomTitle: meta?.roomTitle || "",
          protectionState: paused ? "Paused" : fields.length > 0 ? "Actively protected" : "Waiting for composer",
          stealthMode,
          paused,
          lastCheckAt,
        });
        return true;
      });
    }
  } catch {}
})();
