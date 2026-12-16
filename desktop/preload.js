const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("harness", {
  call: (apiPath, method = "GET", body = null) =>
    ipcRenderer.invoke("bridge:call", { apiPath, method, body }),
  openMockChat: () => ipcRenderer.invoke("simulator:openMockChat"),
  openPermission: (kind) => ipcRenderer.invoke("system:openPermission", kind),
});
