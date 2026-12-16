import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import crypto from "node:crypto";
import { createSyncServer } from "../server.mjs";

test("blind E2EE sync relay stores ciphertext, rejects plaintext and wrong tokens", async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "ch-sync-test-"));
  const server = createSyncServer({ dataDir: dir });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const { port } = server.address();
  const base = `http://127.0.0.1:${port}`;

  try {
    const vaultId = "vault_test_123456";
    const token = "super_secret_token_12345";

    // Reject plaintext payload
    const badRes = await fetch(`${base}/v1/sync/${vaultId}`, {
      method: "PUT",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${token}` },
      body: JSON.stringify({ memories: ["plaintext secret"] }),
    });
    assert.equal(badRes.status, 400);

    // Encrypt with AES-256-GCM (same format as Apple CryptoKit & Android AES/GCM)
    const key = crypto.randomBytes(32);
    const nonce = crypto.randomBytes(12);
    const cipher = crypto.createCipheriv("aes-256-gcm", key, nonce);
    const plaintext = JSON.stringify({ schemaVersion: 2, memories: [{ title: "Wait 24h" }] });
    const ct = Buffer.concat([cipher.update(plaintext, "utf8"), cipher.final()]);
    const tag = cipher.getAuthTag();

    const putRes = await fetch(`${base}/v1/sync/${vaultId}`, {
      method: "PUT",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${token}` },
      body: JSON.stringify({
        vaultId,
        version: 1,
        updatedAt: new Date().toISOString(),
        nonceB64: nonce.toString("base64"),
        ciphertextB64: ct.toString("base64"),
        tagB64: tag.toString("base64"),
      }),
    });
    assert.equal(putRes.status, 200);

    // Wrong token rejected
    const wrongRes = await fetch(`${base}/v1/sync/${vaultId}`, {
      headers: { Authorization: "Bearer wrong_token_99999" },
    });
    assert.equal(wrongRes.status, 403);

    // Correct token retrieves and decrypts cleanly; disallowed Origin must NEVER get Access-Control-Allow-Origin: null
    const getRes = await fetch(`${base}/v1/sync/${vaultId}`, {
      headers: { Authorization: `Bearer ${token}`, Origin: "null" },
    });
    assert.equal(getRes.status, 200);
    assert.equal(getRes.headers.get("access-control-allow-origin"), null);
    const env = await getRes.json();

    const decipher = crypto.createDecipheriv("aes-256-gcm", key, Buffer.from(env.nonceB64, "base64"));
    decipher.setAuthTag(Buffer.from(env.tagB64, "base64"));
    const decrypted = Buffer.concat([
      decipher.update(Buffer.from(env.ciphertextB64, "base64")),
      decipher.final(),
    ]).toString("utf8");
    assert.equal(decrypted, plaintext);
  } finally {
    server.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
