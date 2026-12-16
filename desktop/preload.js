const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("harness", {
  call: (apiPath, method = "GET", body = null) =>
    ipcRenderer.invoke("bridge:call", { apiPath, method, body }),
  openMockChat: () => ipcRenderer.invoke("simulator:openMockChat"),
  openPermission: (kind) => ipcRenderer.invoke("system:openPermission", kind),
  setHudVisible: (visible) => ipcRenderer.invoke("hud:setVisible", visible),
  getHudVisible: () => ipcRenderer.invoke("hud:getVisible"),
  pushHudDecision: (decision) => ipcRenderer.invoke("hud:pushDecision", decision),
  resizeHud: (width, height) => ipcRenderer.invoke("hud:resize", { width, height }),
  triggerReadRoom: () => ipcRenderer.invoke("hud:triggerReadRoom"),
  scheduleWaitTimer: (payload) => ipcRenderer.invoke("wait:schedule", payload),
  listWaitTimers: () => ipcRenderer.invoke("wait:list"),
  showStudio: () => ipcRenderer.invoke("app:showStudio"),
  onStealthChanged: (cb) => ipcRenderer.on("app:stealthChanged", (_e, v) => cb(v)),
  onHudChanged: (cb) => ipcRenderer.on("app:hudChanged", (_e, v) => cb(v)),
  onScreenRead: (cb) => ipcRenderer.on("app:screenRead", (_e, d) => cb(d)),
  onBrief: (cb) => ipcRenderer.on("app:brief", (_e, d) => cb(d)),
  onHudBrief: (cb) => ipcRenderer.on("hud:brief", (_e, d) => cb(d)),
  onHudScreenRead: (cb) => ipcRenderer.on("hud:screenRead", (_e, d) => cb(d)),
  onHudDecision: (cb) => ipcRenderer.on("hud:decision", (_e, d) => cb(d)),
  onToast: (cb) => ipcRenderer.on("app:toast", (_e, m) => cb(m)),
});
