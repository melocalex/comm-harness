const { app, BrowserWindow, Tray, Menu, globalShortcut, ipcMain, shell, screen, nativeImage } = require("electron");
const path = require("path");
const fs = require("fs");
const os = require("os");
const { spawn } = require("child_process");

let mainWindow = null;
let hudWindow = null;
let mockWindow = null;
let tray = null;
let swiftDaemon = null;
let hudEnabled = true;
let stealthMode = true;
let isQuitting = false;

function readBridgeConfig() {
  const cfgPath = path.join(os.homedir(), ".config", "comm-harness", "config.json");
  try {
    const cfg = JSON.parse(fs.readFileSync(cfgPath, "utf8"));
    return {
      port: cfg.bridgePort || 48123,
      token: cfg.bridgeToken || "",
      stealthMode: cfg.stealthMode !== undefined ? cfg.stealthMode : true,
    };
  } catch {
    return { port: 48123, token: "", stealthMode: true };
  }
}

async function callBridge(apiPath, method = "GET", body = null) {
  const { port, token } = readBridgeConfig();
  const headers = { "Content-Type": "application/json" };
  if (token) headers["Authorization"] = `Bearer ${token}`;
  try {
    const res = await fetch(`http://127.0.0.1:${port}${apiPath}`, {
      method,
      headers,
      body: body !== null ? JSON.stringify(body) : undefined,
    });
    const text = await res.text();
    let data = null;
    try {
      data = text ? JSON.parse(text) : null;
    } catch {
      data = { raw: text };
    }
    return { ok: res.ok, status: res.status, data };
  } catch (err) {
    return { ok: false, offline: true, error: String(err) };
  }
}

async function ensureSwiftDaemon() {
  const health = await callBridge("/v1/health");
  if (health.ok) {
    stealthMode = Boolean(health.data?.stealthMode ?? true);
    return;
  }

  const repoRoot = path.resolve(__dirname, "..");
  const candidates = [
    "/Applications/Draft Helper.app/Contents/MacOS/CommHarnessApp",
    path.join(repoRoot, "macos", "build", "Draft Helper.app", "Contents", "MacOS", "CommHarnessApp"),
    path.join(repoRoot, "macos", ".build", "release", "CommHarnessApp"),
    path.join(repoRoot, "macos", ".build", "debug", "CommHarnessApp"),
  ];
  const bin = candidates.find((p) => fs.existsSync(p));
  if (!bin) return;

  swiftDaemon = spawn(bin, ["--background"], {
    stdio: "ignore",
    detached: false,
  });

  for (let i = 0; i < 20; i++) {
    await new Promise((r) => setTimeout(r, 150));
    const h = await callBridge("/v1/health");
    if (h.ok) {
      stealthMode = Boolean(h.data?.stealthMode ?? true);
      break;
    }
  }
}

function createMainWindow() {
  mainWindow = new BrowserWindow({
    width: 1240,
    height: 800,
    minWidth: 960,
    minHeight: 640,
    backgroundColor: "#0f0f0f",
    vibrancy: "under-window",
    visualEffectState: "active",
    titleBarStyle: "hiddenInset",
    trafficLightPosition: { x: 16, y: 15 },
    webPreferences: {
      preload: path.join(__dirname, "preload.js"),
      contextIsolation: true,
      nodeIntegration: false,
    },
  });

  mainWindow.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true });
  mainWindow.loadFile(path.join(__dirname, "renderer", "index.html"));

  // Closing the studio hides it to the macOS menu bar instead of killing your background gate
  mainWindow.on("close", (e) => {
    if (!isQuitting) {
      e.preventDefault();
      mainWindow.hide();
      if (process.platform === "darwin" && app.dock) app.dock.hide();
    }
  });
}

function createHUDWindow() {
  const display = screen.getPrimaryDisplay();
  const { width, height } = display.workAreaSize;
  const hudW = 330;
  const hudH = 88;

  hudWindow = new BrowserWindow({
    width: hudW,
    height: hudH,
    x: width - hudW - 18,
    y: height - hudH - 18,
    frame: false,
    transparent: true,
    hasShadow: true,
    resizable: false,
    movable: true,
    alwaysOnTop: true,
    skipTaskbar: true,
    focusable: false,
    type: process.platform === "darwin" ? "panel" : "toolbar",
    webPreferences: {
      preload: path.join(__dirname, "preload.js"),
      contextIsolation: true,
      nodeIntegration: false,
    },
  });

  hudWindow.setAlwaysOnTop(true, "floating", 1);
  hudWindow.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: true });
  hudWindow.loadFile(path.join(__dirname, "renderer", "hud.html"));
  if (!hudEnabled) hudWindow.hide();
}

function toggleMainWindow() {
  if (!mainWindow || mainWindow.isDestroyed()) {
    createMainWindow();
    return;
  }
  if (mainWindow.isVisible() && mainWindow.isFocused()) {
    mainWindow.hide();
    if (process.platform === "darwin" && app.dock) app.dock.hide();
  } else {
    if (process.platform === "darwin" && app.dock) app.dock.show();
    mainWindow.show();
    mainWindow.focus();
  }
}

function setupTray() {
  // Empty transparent 1x1 icon + clean macOS menu-bar glyph title ("·" in Office Mode, "●" in Normal)
  const emptyIcon = nativeImage.createEmpty();
  tray = new Tray(emptyIcon);
  updateTrayTitle();
  tray.setToolTip("Draft Helper (⌘⇧Space)");

  const rebuildMenu = () => {
    const menu = Menu.buildFromTemplate([
      { label: "Show / Hide Studio (⌘⇧Space)", click: () => toggleMainWindow() },
      { label: "Read Screen Now · Vision OCR (⌘⇧R)", click: () => triggerGlobalScreenRead() },
      { type: "separator" },
      {
        label: "Floating System HUD",
        type: "checkbox",
        checked: hudEnabled,
        click: (item) => {
          hudEnabled = item.checked;
          if (hudWindow && !hudWindow.isDestroyed()) {
            hudEnabled ? hudWindow.showInactive() : hudWindow.hide();
          }
          mainWindow?.webContents.send("app:hudChanged", hudEnabled);
        },
      },
      {
        label: "Office / Stealth Mode (⌘⇧H)",
        type: "checkbox",
        checked: stealthMode,
        click: () => toggleStealthGlobal(),
      },
      { type: "separator" },
      {
        label: "Quit Draft Helper",
        click: () => {
          isQuitting = true;
          app.quit();
        },
      },
    ]);
    tray.setContextMenu(menu);
  };

  tray.on("click", () => rebuildMenu());
  rebuildMenu();
}

function updateTrayTitle() {
  if (!tray) return;
  tray.setTitle(stealthMode ? " ·" : " ●");
}

async function toggleStealthGlobal() {
  stealthMode = !stealthMode;
  updateTrayTitle();
  await callBridge("/v1/mode", "POST", { stealthMode });
  mainWindow?.webContents.send("app:stealthChanged", stealthMode);
  hudWindow?.webContents.send("app:stealthChanged", stealthMode);
}

async function triggerGlobalScreenRead() {
  const res = await callBridge("/v1/screen/read", "POST");
  if (res.ok && res.data) {
    const layout = res.data;
    hudWindow?.webContents.send("hud:screenRead", layout);
    mainWindow?.webContents.send("app:screenRead", layout);

    // Immediately run Proactive Room Briefing (how long to wait + ready-to-use natural answer)
    const conv = {
      platform: layout.platform || "other",
      workspace: "screen",
      conversationId: (layout.detectedRoomTitle || "screen").toLowerCase(),
      title: layout.detectedRoomTitle || "Active Chat",
      kind: (layout.detectedRoomTitle || "").startsWith("#") ? "channel" : "dm",
      keyStrength: "ocr",
      participantNames: (layout.matchedPeople || []).map((p) => p.displayName),
    };
    const briefRes = await callBridge("/v1/room/brief", "POST", {
      conversation: conv,
      window: layout.messages || [],
    });
    if (briefRes.ok && briefRes.data) {
      hudWindow?.webContents.send("hud:brief", briefRes.data);
      mainWindow?.webContents.send("app:brief", briefRes.data);
    }
    if (hudEnabled && hudWindow && !hudWindow.isDestroyed()) {
      hudWindow.showInactive();
    }
  } else {
    if (process.platform === "darwin" && app.dock) app.dock.show();
    mainWindow?.show();
    mainWindow?.focus();
    mainWindow?.webContents.send("app:toast", res.data?.error || "Grant Screen Recording in Settings.");
  }
}

function registerShortcuts() {
  globalShortcut.register("CommandOrControl+Shift+Space", () => toggleMainWindow());
  globalShortcut.register("CommandOrControl+Shift+H", () => toggleStealthGlobal());
  globalShortcut.register("CommandOrControl+Shift+R", () => triggerGlobalScreenRead());
}

// IPC Handlers
ipcMain.handle("bridge:call", async (_event, { apiPath, method = "GET", body = null }) => {
  const res = await callBridge(apiPath, method, body);
  if (apiPath === "/v1/mode" && body && typeof body.stealthMode === "boolean") {
    stealthMode = body.stealthMode;
    updateTrayTitle();
    hudWindow?.webContents.send("app:stealthChanged", stealthMode);
  }
  return res;
});

ipcMain.handle("hud:setVisible", (_event, visible) => {
  hudEnabled = Boolean(visible);
  if (hudWindow && !hudWindow.isDestroyed()) {
    hudEnabled ? hudWindow.showInactive() : hudWindow.hide();
  }
  return { ok: true, hudEnabled };
});

ipcMain.handle("hud:getVisible", () => ({ hudEnabled }));

ipcMain.handle("hud:pushDecision", (_event, decision) => {
  hudWindow?.webContents.send("hud:decision", decision);
  return { ok: true };
});

ipcMain.handle("hud:resize", (_event, { width, height }) => {
  if (hudWindow && !hudWindow.isDestroyed()) {
    const display = screen.getPrimaryDisplay();
    const area = display.workAreaSize;
    hudWindow.setBounds({
      x: area.width - width - 18,
      y: area.height - height - 18,
      width,
      height,
    });
  }
  return { ok: true };
});

ipcMain.handle("hud:triggerReadRoom", async () => {
  await triggerGlobalScreenRead();
  return { ok: true };
});

ipcMain.handle("app:showStudio", () => {
  if (process.platform === "darwin" && app.dock) app.dock.show();
  mainWindow?.show();
  mainWindow?.focus();
  return { ok: true };
});

ipcMain.handle("simulator:openMockChat", async () => {
  const mockPath = path.resolve(__dirname, "..", "simulator", "mock-chat.html");
  if (mockWindow && !mockWindow.isDestroyed()) {
    mockWindow.focus();
    return { ok: true };
  }
  mockWindow = new BrowserWindow({
    width: 1080,
    height: 700,
    title: "#client-delivery - Acme - Slack",
    backgroundColor: "#1a1d21",
    webPreferences: {
      contextIsolation: true,
      nodeIntegration: false,
    },
  });
  mockWindow.loadFile(mockPath);
  return { ok: true };
});

ipcMain.handle("system:openPermission", async (_event, kind) => {
  const urls = {
    accessibility: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
    screen: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
  };
  if (urls[kind]) await shell.openExternal(urls[kind]);
  return { ok: true };
});

app.whenReady().then(async () => {
  await ensureSwiftDaemon();
  setupTray();
  createMainWindow();
  createHUDWindow();
  registerShortcuts();

  app.on("activate", () => {
    if (mainWindow) {
      mainWindow.show();
      mainWindow.focus();
    } else {
      createMainWindow();
    }
  });
});

app.on("will-quit", () => {
  globalShortcut.unregisterAll();
  if (swiftDaemon) {
    try {
      swiftDaemon.kill();
    } catch {}
  }
});
