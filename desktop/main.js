const { app, BrowserWindow, ipcMain, shell } = require("electron");
const path = require("path");
const fs = require("fs");
const os = require("os");
const { spawn } = require("child_process");

let mainWindow = null;
let mockWindow = null;
let swiftDaemon = null;

function readBridgeConfig() {
  const cfgPath = path.join(os.homedir(), ".config", "comm-harness", "config.json");
  try {
    const cfg = JSON.parse(fs.readFileSync(cfgPath, "utf8"));
    return {
      port: cfg.bridgePort || 48123,
      token: cfg.bridgeToken || "",
    };
  } catch {
    return { port: 48123, token: "" };
  }
}

async function isBridgeAlive(port) {
  try {
    const res = await fetch(`http://127.0.0.1:${port}/v1/health`);
    return res.ok;
  } catch {
    return false;
  }
}

async function ensureSwiftDaemon() {
  const { port } = readBridgeConfig();
  if (await isBridgeAlive(port)) return;

  const repoRoot = path.resolve(__dirname, "..");
  const candidates = [
    path.join(repoRoot, "macos", ".build", "release", "CommHarnessApp"),
    path.join(repoRoot, "macos", ".build", "debug", "CommHarnessApp"),
  ];
  const bin = candidates.find((p) => fs.existsSync(p));
  if (!bin) return;

  swiftDaemon = spawn(bin, ["--background"], {
    stdio: "ignore",
    detached: false,
  });

  // Wait briefly for the local HTTP bridge to bind
  for (let i = 0; i < 20; i++) {
    await new Promise((r) => setTimeout(r, 150));
    if (await isBridgeAlive(port)) break;
  }
}

function createWindow() {
  mainWindow = new BrowserWindow({
    width: 1240,
    height: 800,
    minWidth: 960,
    minHeight: 640,
    backgroundColor: "#0f0f0f",
    titleBarStyle: "hiddenInset",
    trafficLightPosition: { x: 16, y: 15 },
    webPreferences: {
      preload: path.join(__dirname, "preload.js"),
      contextIsolation: true,
      nodeIntegration: false,
    },
  });

  mainWindow.loadFile(path.join(__dirname, "renderer", "index.html"));
}

ipcMain.handle("bridge:call", async (_event, { apiPath, method = "GET", body = null }) => {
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
  if (urls[kind]) {
    await shell.openExternal(urls[kind]);
  }
  return { ok: true };
});

app.whenReady().then(async () => {
  await ensureSwiftDaemon();
  createWindow();
  app.on("activate", () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow();
  });
});

app.on("window-all-closed", () => {
  if (swiftDaemon) {
    try {
      swiftDaemon.kill();
    } catch {}
  }
  if (process.platform !== "darwin") app.quit();
});
