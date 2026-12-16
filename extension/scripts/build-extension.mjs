import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const extRoot = path.resolve(__dirname, "..");
const distDir = path.join(extRoot, "dist");
const unpackedDir = path.join(distDir, "unpacked");
const iconsDir = path.join(extRoot, "icons");

// Minimal zero-dependency valid PNG generator for crisp dark shield icons
function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i++) {
    c ^= buf[i];
    for (let k = 0; k < 8; k++) c = (c >>> 1) ^ (0xedb88320 & -(c & 1));
  }
  return (c ^ 0xffffffff) >>> 0;
}

function makeChunk(type, data) {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length, 0);
  const t = Buffer.from(type, "ascii");
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(Buffer.concat([t, data])), 0);
  return Buffer.concat([len, t, data, crc]);
}

function generateShieldPng(size) {
  const raw = Buffer.alloc((size * 4 + 1) * size);
  const cx = size / 2;
  for (let y = 0; y < size; y++) {
    const rowStart = y * (size * 4 + 1);
    raw[rowStart] = 0; // filter none
    for (let x = 0; x < size; x++) {
      const px = rowStart + 1 + x * 4;
      const nx = Math.abs(x + 0.5 - cx) / (size * 0.42);
      const ny = (y + 0.5) / size;

      // Rounded dark square badge background
      const rx = Math.abs(x + 0.5 - cx) / (size * 0.48);
      const ry = Math.abs(y + 0.5 - size / 2) / (size * 0.48);
      const inBadge = Math.max(rx, ry) <= 1.0 && !(rx > 0.78 && ry > 0.78 && Math.hypot(rx - 0.78, ry - 0.78) > 0.22);

      // Shield silhouette inside badge
      const shieldHalfWidth = ny < 0.55 ? 0.66 : Math.max(0, 0.66 * (1 - (ny - 0.55) / 0.34));
      const inShield = ny >= 0.16 && ny <= 0.87 && nx <= shieldHalfWidth;
      const inShieldInner = ny >= 0.23 && ny <= 0.79 && nx <= Math.max(0, shieldHalfWidth - 0.14);

      if (!inBadge) {
        raw[px] = 0; raw[px + 1] = 0; raw[px + 2] = 0; raw[px + 3] = 0;
      } else if (inShield && !inShieldInner) {
        // Crisp light shield border
        raw[px] = 236; raw[px + 1] = 236; raw[px + 2] = 239; raw[px + 3] = 255;
      } else if (inShieldInner) {
        // Subtle dark slate inner shield with left-half accent
        const left = x < cx;
        raw[px] = left ? 44 : 28;
        raw[px + 1] = left ? 47 : 30;
        raw[px + 2] = left ? 56 : 36;
        raw[px + 3] = 255;
      } else {
        // Obsidian #141518 badge background
        raw[px] = 20; raw[px + 1] = 21; raw[px + 2] = 24; raw[px + 3] = 255;
      }
    }
  }

  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(size, 0);
  ihdr.writeUInt32BE(size, 4);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 6; // RGBA
  const idat = zlib.deflateSync(raw, { level: 9 });
  return Buffer.concat([
    Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]),
    makeChunk("IHDR", ihdr),
    makeChunk("IDAT", idat),
    makeChunk("IEND", Buffer.alloc(0)),
  ]);
}

fs.mkdirSync(iconsDir, { recursive: true });
for (const size of [16, 48, 128]) {
  fs.writeFileSync(path.join(iconsDir, `icon-${size}.png`), generateShieldPng(size));
}

const manifest = JSON.parse(fs.readFileSync(path.join(extRoot, "manifest.json"), "utf8"));
const version = manifest.version || "0.2.0";

const RUNTIME_FILES = [
  "manifest.json",
  "background.js",
  "content.js",
  "review-panel.js",
  "styles.css",
  "popup.html",
  "popup.js",
  "shared/core-fallback.js",
  "shared/review.js",
  "shared/questions.js",
  "shared/safeguards.js",
  "shared/extra-adapters.js",
  "icons/icon-16.png",
  "icons/icon-48.png",
  "icons/icon-128.png",
];

fs.rmSync(unpackedDir, { recursive: true, force: true });
fs.mkdirSync(unpackedDir, { recursive: true });

for (const rel of RUNTIME_FILES) {
  const src = path.join(extRoot, rel);
  const dst = path.join(unpackedDir, rel);
  if (!fs.existsSync(src)) {
    throw new Error(`Missing required extension runtime file: ${rel}`);
  }
  fs.mkdirSync(path.dirname(dst), { recursive: true });
  fs.copyFileSync(src, dst);
}

const zipPath = path.join(distDir, `cguard-extension-v${version}.zip`);
fs.rmSync(zipPath, { force: true });
execFileSync("zip", ["-r", "-q", zipPath, "."], { cwd: unpackedDir });

// Verify ZIP contents: manifest.json at root, zero dev/test/secret files
const zipList = execFileSync("unzip", ["-Z1", zipPath], { encoding: "utf8" })
  .split("\n")
  .map((s) => s.trim())
  .filter(Boolean);

if (!zipList.includes("manifest.json")) {
  throw new Error("ZIP does not have manifest.json at root!");
}
for (const entry of zipList) {
  if (/node_modules|package\.json|\.test\.|review\.browser|packaged-slack|\.env|config\.json|voice\.md/i.test(entry)) {
    throw new Error(`Forbidden dev/test/private file found in extension ZIP: ${entry}`);
  }
}

console.log(`Built unpacked extension: ${unpackedDir}`);
console.log(`Built extension ZIP (${zipList.length} files): ${zipPath}`);
