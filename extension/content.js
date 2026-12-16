(() => {
  /**
   * Optional authenticated bridge helper & keyboard shortcuts.
   * Send interception, composer state, and overlay rendering are owned solely by review-panel.js
   * so one draft never produces competing panels or send bypasses.
   */
  const Fallback = window.CommHarnessFallback;
  const platform = Fallback ? Fallback.detectPlatform(window.location.hostname) : "other";

  function bridgeFetch(path, method = "GET", body = null) {
    return new Promise((resolve) => {
      try {
        if (!chrome?.runtime?.sendMessage) {
          resolve({ ok: false, offline: true });
          return;
        }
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

  function saveWaitReminder(roomTitle, minutes) {
    return new Promise((resolve) => {
      try {
        if (!chrome?.runtime?.sendMessage) {
          resolve({ ok: false, offline: true });
          return;
        }
        chrome.runtime.sendMessage({ type: "SAVE_REMINDER", roomTitle, platform, minutes }, (resp) => {
          if (chrome.runtime.lastError || !resp) {
            resolve({ ok: false });
            return;
          }
          resolve(resp);
        });
      } catch {
        resolve({ ok: false });
      }
    });
  }

  window.CGuardBridge = {
    platform,
    bridgeFetch,
    saveWaitReminder,
  };

  if (platform === "other") return;

  // Non-interfering shortcuts: Alt+Shift+H (toggle Office Mode), Alt+1..7 (tag room on local bridge)
  document.addEventListener("keydown", (e) => {
    if (e.altKey && e.shiftKey && !e.ctrlKey && !e.metaKey && (e.code === "KeyH" || e.key === "H" || e.key === "h")) {
      e.preventDefault();
      if (e.repeat || e.isComposing) return;
      try {
        chrome.storage.local.get(["stealthMode"], (res) => {
          const next = !(res.stealthMode !== undefined ? res.stealthMode : true);
          chrome.storage.local.set({ stealthMode: next });
          bridgeFetch("/v1/mode", "POST", { stealthMode: next });
        });
      } catch {}
    }
  });
})();
