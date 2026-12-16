#!/usr/bin/env bash
# Syncs your portable Second Brain Vault (~/.comm-harness-vault) via Git across machines.
# Run once with a private repo URL:
#   ./scripts/sync-vault.sh init git@github.com:<you>/comm-harness-vault.git
# Then anytime to sync:
#   ./scripts/sync-vault.sh
set -euo pipefail
VAULT="${COMM_HARNESS_VAULT:-$HOME/.comm-harness-vault}"
mkdir -p "$VAULT"
cd "$VAULT"

if [[ "${1:-}" == "init" ]]; then
  REMOTE="${2:?Usage: $0 init <private-git-remote-url>}"
  git init -b main
  git remote remove origin 2>/dev/null || true
  git remote add origin "$REMOTE"
  git add -A
  git commit -m "init portable second brain vault" || true
  git push -u origin main
  echo "Portable vault initialized and pushed to $REMOTE"
  exit 0
fi

if [[ ! -d .git ]]; then
  echo "Vault at $VAULT is not a git repo yet."
  echo "Either sync it with Syncthing/iCloud, or run:"
  echo "  $0 init <your-private-vault-git-remote>"
  exit 1
fi

git pull --rebase origin main || true
git add -A
if ! git diff --cached --quiet; then
  git commit -m "sync vault ($(hostname -s) $(date +%Y-%m-%d_%H:%M))"
fi
git push origin main
echo "Vault synced: $VAULT"
