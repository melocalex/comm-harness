# Comm Harness

**[Start with the CGuard guide](docs/CGUARD.md)** for current platform coverage, known limits and the intended experience. Older feature descriptions below include planned behavior.

A quiet, user-first pre-send communication gate, **Second Brain (portable RAG + memories + decision journal)**, and subtle writing helper for **Slack** (macOS desktop + web), **Telegram Web**, and **WhatsApp Web** — designed with an open plain-text vault so it syncs across all your machines and **Android**.

## What it does
- **Invisible on normal messages:** Zero popups and zero friction when your draft is fine.
- **Trilingual (PT-BR, EN, ES) native:** Room reading, decision pressure, buy-time replies, anti-robotic invariants, Second Brain RAG (accent-insensitive), and Apple Vision OCR all run natively in Portuguese, English, and Spanish.
- **On-device Spatial Screen Reader (`⌘⇧R`):** Captures any chat/browser window in RAM via ScreenCaptureKit + Apple Vision OCR, crops out channel sidebars, separates `me` vs `them` bubbles and Slack speaker names, matches speakers against your **People & Teams Map**, and extracts your active draft — zero screenshots saved or sent to cloud.
- **Visual Room-Reading & Screen-Reader Simulator:** Includes a pixel-realistic [Mock Slack/Telegram Simulator](simulator/mock-chat.html) (EN/PT-BR/ES) plus a live bounding-box OCR debug map inside the app's **Room Simulator** tab.
- **People & Teams Map:** Map your boss, execs, direct teammates, other teams, and clients on Day 1 so any room where they appear automatically tightens the envelope and recalls your notes.
- **Action vs. Wait Decision Helper ("Wait is also an option"):** Detects when a thread puts you on the spot for a quick yes/no, commitment, or deadline — offers **Act now**, **Buy Time** (a natural human reply), **Wait / Park 20m**, or **Do Nothing** (logged in your Decision Journal so you never forget it).
- **Portable Second Brain (Offline Hybrid RAG):** Indexes your `memories.jsonl`, `decisions.jsonl`, `voice.md`, and any personal `.md`/`.txt` notes you drop into `docs/` (e.g., personal communication notes). Plain-text and portable across every Mac, Linux box, and **Android** via Syncthing, private Git, iCloud Drive, or JSON bundle export/merge.
- **Burst Buffer (Buffer de Rajada):** First 2 quick messages send normally; on the 3rd consecutive message within 45–60s, Return adds a newline instead of sending so you combine them into one thought (`⏎⏎` sends, or condense with `⌘J`).
- **Human-first minimal-diff rewrites:** Powered by any cheap LLM (OpenRouter, Gemini Flash, OpenAI-compatible, or local Ollama) with deterministic anti-robotic invariants — no corporate AI-speak, no stance flipping, no auto-sending.
- **Office / Stealth Mode (`⌘⇧H` on Mac, `Alt+Shift+H` on web):** Ultra-subtle monochrome dot + neutral writing-helper labels (`tighten tone`, `combine · ⏎⏎`, `defer?`, `review phrasing`) so nothing on screen looks personal or embarrassing if someone walks by your desk.
- **Mechanical safety:** Fail-open `CGEventTap` with watchdog & global panic switch (`⌘⇧⌥P`), RAM-only drafts (15-min TTL), and privacy redaction before any cloud call.

## Repository layout
- `macos/` — Swift 6 package containing:
  - `CommHarnessCore` — Shared audience resolver, Tier 0 deterministic rules, Decision Pressure detector, privacy redactor, pluggable LLM router (OpenRouter / Gemini / OpenAI / Ollama), anti-robotic rewrite validator, portable `SecondBrainVault` + hybrid `SecondBrainRAG`, Office Stealth copy engine, and local loopback HTTP bridge (`127.0.0.1:48123`).
  - `CommHarnessApp` — Native macOS AppKit/SwiftUI menu-bar app (`●`/`·`), Slack Desktop Accessibility adapter, fail-open KeyGate tap, non-activating stealth chip & diff panel, Scratchpad & Second Brain workspace (`⌘⇧S`), and Settings UI.
- `extension/` — Chrome Extension (Manifest V3) for **Telegram Web**, **Slack Web**, and **WhatsApp Web** talking to the shared local Core daemon (with built-in offline Tier 0 fallback).
- `docs/PORTABLE_VAULT_AND_ANDROID.md` — Portable multi-machine vault format & Android compatibility guide.
- `scripts/run-mac.sh` — Build and launch the macOS menu-bar app + local Core bridge.

## Quick start

### 1. Build & run tests
```bash
cd macos && swift test
cd ../extension && node --test
```

### 2. Run the macOS app (menu bar + Slack Desktop + local bridge for Chrome)
```bash
./scripts/run-mac.sh
```
Click the subtle dot (`·` / `●`) in your macOS menu bar → **Open Draft & Second Brain (`⌘⇧S`)**:
1. In **Settings**, pick your provider (**OpenRouter**, **Gemini Flash**, **OpenAI-compatible**, or **Local Ollama**) and paste your API key (saved locally with `0600` permissions in `~/.config/comm-harness/config.json`, never in git).
2. Point **Vault folder** to any synced directory (e.g., Syncthing, iCloud Drive, or a private Git repo) to share memories, decisions, profiles, and voice across all your machines + Android.
3. Drop any personal communication notes (like `how-to-talk-to-alex.md` or `work-at-the-foundation.md`) into `~/.comm-harness-vault/docs/` for instant Second Brain RAG recall.
4. Grant **Accessibility** permission if you want Slack Desktop interception (optional — web chats and Scratchpad work without it).

### 3. Load the Chrome Extension (Telegram Web, Slack Web, WhatsApp Web)
1. Open `chrome://extensions` in Chrome and enable **Developer mode**.
2. Click **Load unpacked** and select `extension/`.
3. Open Telegram Web (`web.telegram.org`), Slack Web (`app.slack.com`), or WhatsApp Web (`web.whatsapp.com`).
   - `Alt+Shift+H` toggles **Office / Stealth Mode**
   - `Alt+1..6` tags the current room (`work_internal`, `work_client`, `recruiting_exec`, `community`, `friend`, `family`), `Alt+7` marks an incident channel.
