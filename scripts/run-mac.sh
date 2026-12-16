#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/macos"
swift build -c release --product CommHarnessApp
exec "$ROOT/macos/.build/release/CommHarnessApp"
