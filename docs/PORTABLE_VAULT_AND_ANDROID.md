# Portable Second Brain Vault & Android Compatibility

Your Second Brain (memories, decisions, audience profiles, and voice guide) is stored as **plain-text, open files** so it works identically across every Mac, Linux machine, and **Android** device with zero vendor lock-in.

## Vault Layout (default: `~/.comm-harness-vault/`)
```text
~/.comm-harness-vault/
├── memories.jsonl     # Append/merge-friendly JSONL (1 memory per line, UUID + updatedAt + deleted tombstone)
├── decisions.jsonl    # Decision journal (act_now / wait / no_action, waitUntil, reasoning, outcome)
├── profiles.json      # Audience profiles (domains, power dynamic, privacy bands, if-then rules)
├── voice.md           # Your human voice & anti-robotic communication guidelines
└── docs/              # Drop any personal .md or .txt notes here (e.g., how-to-talk-to-alex.md) for automatic RAG indexing
```

## Syncing Across Every Machine (including Android)
Choose whichever fits your workflow:
1. **Syncthing (recommended for Mac + Android):** Sync `~/.comm-harness-vault` directly to a folder on your Android device (peer-to-peer, end-to-end encrypted, no cloud).
2. **Private Git repo:** Initialize git inside `~/.comm-harness-vault` and pull/push across machines. JSONL + sorted JSON makes merges clean.
3. **iCloud Drive / Dropbox:** Point `vaultPath` in Settings (or `COMM_HARNESS_VAULT` env var) to any synced folder.
4. **Bundle Export/Import:** Use **Second Brain → Export Bundle / Import & Merge** (or `GET /v1/vault/export` + `POST /v1/vault/import`). Merging is deterministic by `id` + `updatedAt`, and user-pinned audience profiles are never downgraded by inferred ones.

## Android App Architecture (Next Milestone)
The Android Kotlin client (`android/`, Phase 3) reads and writes this exact same Vault schema and JSON contract:
- **Sync:** Reads the Syncthing/local vault folder directly (offline-first) or pairs with your Mac over LAN/Tailscale (`OWN_DEVICES` band) via the same `/v1/*` HTTP contract.
- **Surfaces:** `AccessibilityService` (`isAccessibilityTool=false`, installed via `adb`) + `NotificationListenerService` for WhatsApp, Telegram, Slack, and Discord.
- **Stealth UX:** Ultra-subtle floating monochrome pill (never covers the input or Send button) with one-tap **Buy Time / Wait 20m / Tighten** actions.
