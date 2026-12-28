#!/usr/bin/env bash
set -euo pipefail

VERSION="2026.12.28.repo-trial.1"
BUNDLE_URL="https://bitcadia.github.io/fleet/nibiru-fleet-2026.12.28.repo-trial.1.tar.gz"
BUNDLE_SHA256="a1873cb0f4ac16a9893f83f9395e78bec1163a4ef78e79faa4ac36fda15904e2"
KEYS_URL="https://bitcadia.github.io/fleet/authorized_keys.txt"
SIGNING_PUBKEY="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBG8cs6M/10z+Mg7uknIfvbUzb+WM8g0aX/MgCSM61Wk nibiru-fleet-signer"
ACCESS_POLICY="repo:bitcadia/Nibiru-Tools/Nibiru-Tools"
SYNC_INTERVAL_HOURS="24"
INSTALL_DIR="${NIBIRU_FLEET_HOME:-$HOME/.local/share/nibiru-fleet}"
INSTALL_DIR="${INSTALL_DIR%/}"
if [ -z "$INSTALL_DIR" ] || [ "$INSTALL_DIR" = "/" ]; then
  echo "Error: NIBIRU_FLEET_HOME cannot be empty or /." >&2
  exit 1
fi

export PATH="$HOME/.local/bin:$HOME/.local/share/mise/shims:/opt/homebrew/bin:/usr/local/bin:$PATH"

verify_sha256() {
  local file="$1"
  local expected="$2"
  local actual=""
  if command -v sha256sum >/dev/null 2>&1; then
    actual="$(sha256sum "$file" | awk '{print $1}')"
  elif command -v shasum >/dev/null 2>&1; then
    actual="$(shasum -a 256 "$file" | awk '{print $1}')"
  else
    echo "Error: neither sha256sum nor shasum is installed; cannot verify bundle integrity." >&2
    exit 1
  fi
  if [ "$actual" != "$expected" ]; then
    echo "Error: SHA-256 mismatch for $BUNDLE_URL" >&2
    echo "  expected: $expected" >&2
    echo "  actual:   $actual" >&2
    exit 1
  fi
}

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT

set -- --test-access "$@"
TRIAL=false
for arg in "$@"; do
  case "$arg" in
    --test-access) TRIAL=true ;;
    --test-access=*) echo "Use --test-access without a value." >&2; exit 1 ;;
  esac
done

ARCHIVE="$TMP_DIR/nibiru-fleet.tar.gz"
echo "Downloading Nibiru Fleet $VERSION..."
curl -fsSL --connect-timeout 10 --max-time 60 "$BUNDLE_URL" -o "$ARCHIVE"
verify_sha256 "$ARCHIVE" "$BUNDLE_SHA256"

if $TRIAL; then
  if [ ! -f "$INSTALL_DIR/fleet/mise.toml" ]; then
    echo "Access trials require an existing Fleet installation." >&2
    exit 1
  fi
  tar -xzf "$ARCHIVE" -C "$TMP_DIR"
  export MISE_CEILING_PATHS="$INSTALL_DIR"
  mise exec -C "$INSTALL_DIR/fleet" bun http:devtunnel -- bun "$TMP_DIR/fleet/onboard.ts" "$@"
  exit 0
fi
