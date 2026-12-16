const protectionBadge = document.getElementById("protectionBadge");
const tabSite = document.getElementById("tabSite");
const tabEditor = document.getElementById("tabEditor");
const localRulesStatus = document.getElementById("localRulesStatus");
const bridgeStatus = document.getElementById("bridgeStatus");
const stealthToggle = document.getElementById("stealthToggle");
const panicToggle = document.getElementById("panicToggle");
const remindersCard = document.getElementById("remindersCard");
const remindersList = document.getElementById("remindersList");

function sendMsg(msg) {
  return new Promise((resolve) => {
    try {
      chrome.runtime.sendMessage(msg, (resp) => {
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

function queryActiveTabStatus() {
  return new Promise((resolve) => {
    try {
      if (!chrome?.tabs?.query) {
        resolve(null);
        return;
      }
      chrome.tabs.query({ active: true, currentWindow: true }, (tabs) => {
        const tab = tabs && tabs[0];
        if (!tab || !tab.id) {
          resolve(null);
          return;
        }
        chrome.tabs.sendMessage(tab.id, { type: "GET_TAB_STATUS" }, (resp) => {
          if (chrome.runtime.lastError || !resp) {
            resolve({ site: tab.url ? new URL(tab.url).hostname : "Unsupported", editorFound: false, unsupported: true });
            return;
          }
          resolve(resp);
        });
      });
    } catch {
      resolve(null);
    }
  });
}

function renderReminders(list) {
  if (!Array.isArray(list) || list.length === 0) {
    remindersCard.hidden = true;
    remindersList.innerHTML = "";
    return;
  }
  remindersCard.hidden = false;
  remindersList.innerHTML = "";
  for (const r of list) {
    const minsLeft = Math.max(1, Math.ceil((r.dueAt - Date.now()) / 60_000));
    const row = document.createElement("div");
    row.className = "rem-item";
    const label = document.createElement("span");
    label.textContent = `${stealthToggle.checked ? "Reminder" : r.roomTitle} · ${minsLeft}m left`;
    const btn = document.createElement("button");
    btn.type = "button";
    btn.textContent = "Cancel";
    btn.addEventListener("click", async () => {
      const resp = await sendMsg({ type: "REMOVE_REMINDER", id: r.id });
      renderReminders(resp.list || []);
    });
    row.append(label, btn);
    remindersList.appendChild(row);
  }
}

function updateBadge(paused, tabInfo) {
  if (paused) {
    protectionBadge.textContent = "Paused";
    protectionBadge.className = "pill warn";
    localRulesStatus.textContent = "Paused (passthrough)";
    return;
  }
  localRulesStatus.textContent = tabInfo?.ok ? "Local rules loaded" : "Tab not verified";
  if (tabInfo && tabInfo.editorFound) {
    protectionBadge.textContent = tabInfo.protectionState || "Composer detected";
    protectionBadge.className = "pill warn";
  } else {
    protectionBadge.textContent = tabInfo?.ok ? "Waiting for composer" : "No connection";
    protectionBadge.className = "pill";
  }
}

async function init() {
  const local = await chrome.storage.local.get(["stealthMode", "panicMode", "bridgeReview", "selfAliases"]);
  const aliases = document.getElementById("selfAliases");
  aliases.value = local.selfAliases ?? "Alex, @alex";
  aliases.closest(".row").hidden = local.stealthMode !== false;
  aliases.closest(".row").style.display = local.stealthMode !== false ? "none" : "";
  aliases.onchange = () => chrome.storage.local.set({ selfAliases:aliases.value.trim() });
  const bridgeReview = document.getElementById("bridgeReview");
  bridgeReview.checked = !!local.bridgeReview;
  bridgeReview.onchange = () => chrome.storage.local.set({bridgeReview: bridgeReview.checked});
  stealthToggle.checked = local.stealthMode !== false;
  panicToggle.checked = Boolean(local.panicMode);

  const [tabInfo, remResp, health] = await Promise.all([
    queryActiveTabStatus(),
    sendMsg({ type: "LIST_REMINDERS" }),
    sendMsg({ type: "BRIDGE_FETCH", path: "/v1/health", method: "GET" }),
  ]);

  if (tabInfo) {
    tabSite.textContent = tabInfo.site || "—";
    tabEditor.textContent = tabInfo.unsupported
      ? "Not on a supported site"
      : tabInfo.editorFound
      ? `Detected (${tabInfo.composerCount})`
      : "No open composer";
  } else {
    tabSite.textContent = "Extension popup";
    tabEditor.textContent = "—";
  }

  updateBadge(panicToggle.checked, tabInfo);
  renderReminders(remResp.list || []);

  if (health.ok && health.data) {
    bridgeStatus.textContent = health.authenticated
      ? "Connected (authenticated)"
      : "Reachable (token not configured)";
    if (typeof health.data.stealthMode === "boolean") {
      const synced = await chrome.storage.local.get(["stealthMode"]);
      const effectiveStealth = synced.stealthMode !== false;
      if (stealthToggle.checked !== effectiveStealth) {
        stealthToggle.checked = effectiveStealth;
        aliases.closest(".row").hidden = effectiveStealth;
        aliases.closest(".row").style.display = effectiveStealth ? "none" : "";
        renderReminders(remResp.list || []);
      }
    }
  } else if (health.status === 401 || health.status === 403) {
    bridgeStatus.textContent = "Auth required (check token)";
  } else {
    bridgeStatus.textContent = "Offline (local rules active)";
  }
}

stealthToggle.addEventListener("change", async () => {
  const stealthMode = stealthToggle.checked;
  document.getElementById("selfAliases").closest(".row").hidden = stealthMode;
  document.getElementById("selfAliases").closest(".row").style.display = stealthMode ? "none" : "";
  remindersList.replaceChildren();
  await chrome.storage.local.set({ stealthMode });
  renderReminders((await sendMsg({type:"LIST_REMINDERS"})).list || []);
  await sendMsg({ type: "BRIDGE_FETCH", path: "/v1/mode", method: "POST", body: { stealthMode } });
});

panicToggle.addEventListener("change", async () => {
  const panicMode = panicToggle.checked;
  await chrome.storage.local.set({ panicMode });
  await sendMsg({ type: "BRIDGE_FETCH", path: "/v1/mode", method: "POST", body: { panicMode } });
  const tabInfo = await queryActiveTabStatus();
  updateBadge(panicMode, tabInfo);
});

init();
