const statusEl = document.getElementById("bridgeStatus");
const stealthToggle = document.getElementById("stealthToggle");
const panicToggle = document.getElementById("panicToggle");
const memTitle = document.getElementById("memTitle");
const memBody = document.getElementById("memBody");
const saveMemBtn = document.getElementById("saveMemBtn");
const memStatus = document.getElementById("memStatus");

function bridgeFetch(path, method = "GET", body = null) {
  return new Promise((resolve) => {
    chrome.runtime.sendMessage({ type: "BRIDGE_FETCH", path, method, body }, (resp) => {
      resolve(resp || { ok: false, offline: true });
    });
  });
}

async function init() {
  const local = await chrome.storage.local.get(["stealthMode", "panicMode"]);
  stealthToggle.checked = local.stealthMode !== undefined ? local.stealthMode : true;
  panicToggle.checked = Boolean(local.panicMode);

  const health = await bridgeFetch("/v1/health", "GET");
  if (health.ok && health.data) {
    statusEl.textContent = `connected · ${health.data.memoryCount} notes`;
    stealthToggle.checked = Boolean(health.data.stealthMode);
    panicToggle.checked = Boolean(health.data.panicMode);
  } else {
    statusEl.textContent = "offline fallback";
  }
}

stealthToggle.addEventListener("change", async () => {
  const stealthMode = stealthToggle.checked;
  await chrome.storage.local.set({ stealthMode });
  await bridgeFetch("/v1/mode", "POST", { stealthMode });
});

panicToggle.addEventListener("change", async () => {
  const panicMode = panicToggle.checked;
  await chrome.storage.local.set({ panicMode });
  await bridgeFetch("/v1/mode", "POST", { panicMode });
});

saveMemBtn.addEventListener("click", async () => {
  const title = memTitle.value.trim();
  const content = memBody.value.trim();
  if (!title || !content) return;
  const resp = await bridgeFetch("/v1/memories", "POST", {
    kind: "rule",
    title,
    content,
    importance: 4,
  });
  if (resp.ok) {
    memTitle.value = "";
    memBody.value = "";
    memStatus.textContent = "Saved to portable vault.";
  } else {
    memStatus.textContent = "Start macOS app to save to vault.";
  }
});

init();
