import http from "node:http";
import fs from "node:fs";
import path from "node:path";
import os from "node:os";
import crypto from "node:crypto";

/**
 * Blind end-to-end encrypted (AES-256-GCM) vault sync relay.
 * - Never sees plaintext memories, profiles, open loops, decisions, or voice.md.
 * - Stores only { vaultId, version, updatedAt, nonceB64, ciphertextB64, tagB64 }.
 * - Authenticates each vaultId with a hashed Bearer token (first PUT registers token hash).
 */
export function createSyncServer({
  dataDir = process.env.SYNC_DATA_DIR || path.join(os.homedir(), ".comm-harness-sync-data"),
  maxBodyBytes = 5 * 1024 * 1024,
  maxRequestsPerMinute = 120,
} = {}) {
  fs.mkdirSync(dataDir, { recursive: true, mode: 0o700 });
  try { fs.chmodSync(dataDir, 0o700); } catch {}
  const requestWindows = new Map();
  const allowedOrigin = process.env.SYNC_ALLOWED_ORIGIN || "";

  function sanitizeVaultId(raw) {
    const clean = String(raw || "").trim();
    if (!/^[A-Za-z0-9_-]{8,96}$/.test(clean)) return null;
    return clean;
  }

  function hashToken(token) {
    return crypto.createHash("sha256").update(String(token || "")).digest("hex");
  }

  function safeEqual(a, b) {
    const ba = Buffer.from(a);
    const bb = Buffer.from(b);
    if (ba.length !== bb.length) return false;
    return crypto.timingSafeEqual(ba, bb);
  }

  function extractBearer(req) {
    const auth = req.headers["authorization"] || "";
    if (auth.startsWith("Bearer ")) return auth.slice(7).trim();
    return "";
  }

  function readBody(req) {
    return new Promise((resolve, reject) => {
      const chunks = [];
      let total = 0;
      req.on("data", (chunk) => {
        total += chunk.length;
        if (total > maxBodyBytes) {
          reject(new Error("Payload too large"));
          req.destroy();
          return;
        }
        chunks.push(chunk);
      });
      req.on("end", () => resolve(Buffer.concat(chunks).toString("utf8")));
      req.on("error", reject);
    });
  }

  function rateLimited(req) {
    const key = req.socket.remoteAddress || "unknown";
    const now = Date.now();
    if (requestWindows.size > 1024) {
      for (const [k, v] of requestWindows) {
        if (now - v.start >= 60_000) requestWindows.delete(k);
      }
    }
    const window = requestWindows.get(key) || { start: now, count: 0 };
    if (now - window.start >= 60_000) { window.start = now; window.count = 0; }
    window.count += 1;
    requestWindows.set(key, window);
    return window.count > maxRequestsPerMinute;
  }

  function corsHeaders(origin) {
    const permitted = allowedOrigin && origin === allowedOrigin ? origin : null;
    if (!permitted) return {};
    return {
      "Access-Control-Allow-Origin": permitted,
      "Access-Control-Allow-Methods": "GET, PUT, OPTIONS",
      "Access-Control-Allow-Headers": "Content-Type, Authorization",
      Vary: "Origin",
    };
  }

  function sendJson(res, status, payload) {
    const body = JSON.stringify(payload);
    res.writeHead(status, {
      "Content-Type": "application/json; charset=utf-8",
      "Content-Length": Buffer.byteLength(body),
      ...corsHeaders(res._commOrigin || ""),
    });
    res.end(body);
  }

  return http.createServer(async (req, res) => {
    try {
      res._commOrigin = req.headers.origin || "";
      req.setTimeout(15_000, () => req.destroy());
      if (rateLimited(req)) {
        sendJson(res, 429, { error: "rate limit exceeded" });
        return;
      }
      if (req.method === "OPTIONS") {
        res.writeHead(204, {
          ...corsHeaders(req.headers.origin || ""),
        });
        res.end();
        return;
      }

      const url = new URL(req.url || "/", "http://127.0.0.1");

      if (req.method === "GET" && url.pathname === "/health") {
        sendJson(res, 200, { ok: true, service: "comm-harness-e2ee-sync", blind: true });
        return;
      }

      const match = url.pathname.match(/^\/v1\/sync\/([^/]+)$/);
      if (!match) {
        sendJson(res, 404, { error: "not found" });
        return;
      }

      const vaultId = sanitizeVaultId(match[1]);
      if (!vaultId) {
        sendJson(res, 400, { error: "invalid vaultId (8-96 alphanumeric/_/- chars)" });
        return;
      }

      const token = extractBearer(req);
      if (token.length < 8) {
        sendJson(res, 401, { error: "missing or short Bearer token" });
        return;
      }

      const tokenHash = hashToken(token);
      const authFile = path.join(dataDir, `${vaultId}.auth`);
      const blobFile = path.join(dataDir, `${vaultId}.enc.json`);

      if (req.method === "PUT") {
        const raw = await readBody(req);
        let env;
        try {
          env = JSON.parse(raw);
        } catch {
          sendJson(res, 400, { error: "invalid JSON" });
          return;
        }

        // Reject plaintext payloads: require strict AES-GCM ciphertext envelope
        if (
          typeof env.nonceB64 !== "string" ||
          typeof env.ciphertextB64 !== "string" ||
          typeof env.tagB64 !== "string" ||
          env.nonceB64.length < 12 ||
          env.ciphertextB64.length < 8 ||
          env.tagB64.length < 16
        ) {
          sendJson(res, 400, { error: "blind relay requires encrypted AES-GCM envelope (nonceB64, ciphertextB64, tagB64)" });
          return;
        }

        if (fs.existsSync(authFile)) {
          const storedHash = fs.readFileSync(authFile, "utf8").trim();
          if (!safeEqual(storedHash, tokenHash)) {
            sendJson(res, 403, { error: "invalid vault token" });
            return;
          }
        } else {
          fs.writeFileSync(authFile, tokenHash, { mode: 0o600 });
        }

        const stored = {
          vaultId,
          version: Number(env.version) || Math.floor(Date.now() / 1000),
          updatedAt: env.updatedAt || new Date().toISOString(),
          nonceB64: env.nonceB64,
          ciphertextB64: env.ciphertextB64,
          tagB64: env.tagB64,
        };
        if (fs.existsSync(blobFile)) {
          const previous = JSON.parse(fs.readFileSync(blobFile, "utf8"));
          if (Number.isFinite(Number(env.version)) && Number(env.version) < Number(previous.version)) {
            sendJson(res, 409, { error: "stale vault version", currentVersion: previous.version });
            return;
          }
        }
        const tmp = `${blobFile}.${process.pid}.${crypto.randomBytes(4).toString("hex")}.tmp`;
        fs.writeFileSync(tmp, JSON.stringify(stored), { mode: 0o600 });
        fs.renameSync(tmp, blobFile);

        sendJson(res, 200, { ok: true, vaultId, version: stored.version });
        return;
      }

      if (req.method === "GET") {
        if (!fs.existsSync(authFile) || !fs.existsSync(blobFile)) {
          sendJson(res, 404, { error: "vault not synced yet" });
          return;
        }
        const storedHash = fs.readFileSync(authFile, "utf8").trim();
        if (!safeEqual(storedHash, tokenHash)) {
          sendJson(res, 403, { error: "invalid vault token" });
          return;
        }
        const blob = JSON.parse(fs.readFileSync(blobFile, "utf8"));
        sendJson(res, 200, blob);
        return;
      }

      sendJson(res, 405, { error: "method not allowed" });
    } catch (err) {
      sendJson(res, 500, { error: String(err.message || err) });
    }
  });
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const port = Number(process.env.PORT || 48200);
  const host = process.env.HOST || "0.0.0.0";
  const server = createSyncServer();
  server.listen(port, host, () => {
    console.log(`[comm-harness-sync] Blind E2EE sync relay listening on http://${host}:${port}`);
  });
}
