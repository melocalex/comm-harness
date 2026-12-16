const DEFAULT_BRIDGE_URL = "http://127.0.0.1:48123";

async function getBridgeConfig() {
  const data = await chrome.storage.local.get(["bridgeUrl", "bridgeToken", "stealthMode"]);
  return {
    bridgeUrl: (data.bridgeUrl || DEFAULT_BRIDGE_URL).replace(/\/$/, ""),
    bridgeToken: data.bridgeToken || "",
    stealthMode: data.stealthMode !== undefined ? data.stealthMode : true,
  };
}

chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
  if (!msg || msg.type !== "BRIDGE_FETCH") return false;

  (async () => {
    try {
      const cfg = await getBridgeConfig();
      const headers = { "Content-Type": "application/json" };
      if (cfg.bridgeToken) {
        headers["Authorization"] = `Bearer ${cfg.bridgeToken}`;
      }
      const res = await fetch(`${cfg.bridgeUrl}${msg.path}`, {
        method: msg.method || "GET",
        headers,
        body: msg.body ? JSON.stringify(msg.body) : undefined,
      });
      const text = await res.text();
      let json = null;
      try {
        json = text ? JSON.parse(text) : null;
      } catch {
        json = { raw: text };
      }
      sendResponse({ ok: res.ok, status: res.status, data: json });
    } catch (err) {
      sendResponse({ ok: false, offline: true, error: String(err) });
    }
  })();

  return true; // keep channel open for async response
});
