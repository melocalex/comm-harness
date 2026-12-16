#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/macos"
swift build --product CommHarnessApp
cd "$ROOT/desktop"
if [[ ! -d node_modules ]]; then
  pnpm install
fi
exec pnpm start
