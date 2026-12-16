const DEFAULT_BRIDGE_URL = "http://127.0.0.1:48123";
const BRIDGE_TIMEOUT_MS = 3000;
const ALLOWED_METHODS = new Set(["GET", "POST"]);
const ALLOWED_PATH_PREFIX = "/v1/";

function isSafeLocalBridgeUrl(raw) {
  try {
    const parsed = new URL(String(raw || DEFAULT_BRIDGE_URL));
    if (parsed.protocol !== "http:") return false;
    if (parsed.hostname !== "127.0.0.1" && parsed.hostname !== "localhost") return false;
    return true;
  } catch {
    return false;
  }
}

function isSafeApiPath(p) {
  if (typeof p !== "string") return false;
  if (!p.startsWith(ALLOWED_PATH_PREFIX)) return false;
  if (p.includes("..") || p.includes("://") || /\s/.test(p)) return false;
  return true;
}

async function getBridgeConfig() {
  const data = await chrome.storage.local.get(["bridgeUrl", "bridgeToken", "stealthMode", "panicMode"]);
  const candidate = (data.bridgeUrl || DEFAULT_BRIDGE_URL).replace(/\/$/, "");
  return {
    bridgeUrl: isSafeLocalBridgeUrl(candidate) ? candidate : DEFAULT_BRIDGE_URL,
    bridgeToken: typeof data.bridgeToken === "string" ? data.bridgeToken.trim() : "",
    stealthMode: data.stealthMode !== undefined ? Boolean(data.stealthMode) : true,
    panicMode: Boolean(data.panicMode),
  };
}

async function fetchLocalBridge(path, method = "GET", body = null) {
  const normalizedMethod = String(method || "GET").toUpperCase();
  if (!ALLOWED_METHODS.has(normalizedMethod) || !isSafeApiPath(path)) {
    return { ok: false, status: 400, error: "Invalid bridge request" };
  }

  const cfg = await getBridgeConfig();
  if (path === "/v1/evaluate" && (!cfg.bridgeToken || cfg.panicMode)) {
    return { ok: false, status: 403, error: "Pair and enable CGuard first" };
  }
  if (!isSafeLocalBridgeUrl(cfg.bridgeUrl)) {
    return { ok: false, status: 400, error: "Blocked non-local bridge URL" };
  }

  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), BRIDGE_TIMEOUT_MS);

  try {
    const headers = { "Content-Type": "application/json" };
    if (cfg.bridgeToken) {
      headers["Authorization"] = `Bearer ${cfg.bridgeToken}`;
    }
    const res = await fetch(`${cfg.bridgeUrl}${path}`, {
      method: normalizedMethod,
      redirect: "error",
      headers,
      body: body != null && normalizedMethod === "POST" ? JSON.stringify(body) : undefined,
      signal: controller.signal,
    });
    const text = await res.text();
    let json = null;
    try {
      json = text ? JSON.parse(text) : null;
    } catch {
      json = { raw: text };
    }
    if (res.ok && json && typeof json.stealthMode === "boolean" && typeof json.stealthModeChangedAt === "string") {
      try {
        const stored = await chrome.storage.local.get(["lastMacStealthAt", "stealthMode"]);
        if (path === "/v1/mode") {
          await chrome.storage.local.set({ lastMacStealthAt: json.stealthModeChangedAt });
        } else if (stored.lastMacStealthAt !== json.stealthModeChangedAt) {
          const next = { lastMacStealthAt: json.stealthModeChangedAt };
          // Propagate Mac Stealth transitions to all open tabs immediately
          if (Boolean(stored.stealthMode) !== json.stealthMode) {
            next.stealthMode = json.stealthMode;
          }
          await chrome.storage.local.set(next);
        }
      } catch {}
    }
    return {
      ok: res.ok,
      status: res.status,
      authenticated: res.status !== 401 && res.status !== 403 && Boolean(cfg.bridgeToken),
      data: json,
    };
  } catch (err) {
    return {
      ok: false,
      offline: true,
      timedOut: err && err.name === "AbortError",
      error: String(err),
    };
  } finally {
    clearTimeout(timeout);
  }
}

async function saveReminder(reminder) {
  const data = await chrome.storage.local.get(["cguardReminders"]);
  const now = Date.now();
  const list = Array.isArray(data.cguardReminders)
    ? data.cguardReminders.filter((r) => r && r.dueAt > now && r.id !== reminder.id)
    : [];
  list.push(reminder);
  await chrome.storage.local.set({ cguardReminders: list });
  return list;
}

async function removeReminder(id) {
  const data = await chrome.storage.local.get(["cguardReminders"]);
  const list = Array.isArray(data.cguardReminders)
    ? data.cguardReminders.filter((r) => r && r.id !== id)
    : [];
  await chrome.storage.local.set({ cguardReminders: list });
  return list;
}

chrome.runtime.onMessage.addListener((msg, sender, sendResponse) => {
  // Reject messages from outside this extension
  if (!sender || sender.id !== chrome.runtime.id || !msg || typeof msg.type !== "string") {
    return false;
  }

  if (msg.type === "BRIDGE_FETCH") {
    fetchLocalBridge(msg.path, msg.method, msg.body).then(sendResponse);
    return true;
  }

  if (msg.type === "SAVE_REMINDER") {
    const minutes = Math.max(1, Math.min(1440, Number(msg.minutes || 15)));
    const now = Date.now();
    const reminder = {
      id: `${now}-${Math.random().toString(36).slice(2, 8)}`,
      roomTitle: String(msg.roomTitle || "Chat").slice(0, 80),
      platform: String(msg.platform || "web").slice(0, 32),
      createdAt: now,
      dueAt: now + minutes * 60_000,
      minutes,
    };
    saveReminder(reminder).then((list) => sendResponse({ ok: true, reminder, list }));
    return true;
  }

  if (msg.type === "REMOVE_REMINDER") {
    removeReminder(String(msg.id || "")).then((list) => sendResponse({ ok: true, list }));
    return true;
  }

  if (msg.type === "LIST_REMINDERS") {
    chrome.storage.local.get(["cguardReminders"]).then((data) => {
      const now = Date.now();
      const list = Array.isArray(data.cguardReminders)
        ? data.cguardReminders.filter((r) => r && r.dueAt > now)
        : [];
      sendResponse({ ok: true, list });
    });
    return true;
  }

  return false;
});
