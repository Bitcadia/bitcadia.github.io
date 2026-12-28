#!/usr/bin/env bash
set -euo pipefail

VERSION="2026.12.28.3932"
BUNDLE_URL="https://bitcadia.github.io/fleet/nibiru-fleet-2026.12.28.3932.tar.gz"
BUNDLE_SHA256="7ef98f63eff6c72fcf9997661ce0a41e6e1909b651a6b8ee66623fd20e98b783"
KEYS_URL="https://bitcadia.github.io/fleet/authorized_keys.txt"
SIGNING_PUBKEY="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBG8cs6M/10z+Mg7uknIfvbUzb+WM8g0aX/MgCSM61Wk nibiru-fleet-signer"
ACCESS_POLICY="org:Bitcadia"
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

for arg in "$@"; do
  case "$arg" in
    --test-access|--test-access=*) echo "This installer only supports GitHub enrollment." >&2; exit 1 ;;
  esac
done

ARCHIVE="$TMP_DIR/nibiru-fleet.tar.gz"
echo "Downloading Nibiru Fleet $VERSION..."
curl -fsSL --connect-timeout 10 --max-time 60 "$BUNDLE_URL" -o "$ARCHIVE"
verify_sha256 "$ARCHIVE" "$BUNDLE_SHA256"

echo "Fleet uses GitHub for Dev Tunnels. If prompted, enter your private device code at https://github.com/login/device."
if [ -f "$INSTALL_DIR/fleet/mise.toml" ]; then
  tar -xzf "$ARCHIVE" -C "$TMP_DIR"
  MISE_CEILING_PATHS="$INSTALL_DIR" mise exec -C "$INSTALL_DIR/fleet" bun -- bun "$TMP_DIR/fleet/onboard.ts" --check-enrollment --default-access "$ACCESS_POLICY" "$@"
fi

mkdir -p "$(dirname "$INSTALL_DIR")"
STAGE_DIR="$INSTALL_DIR.next.$$"
rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR"
tar -xzf "$ARCHIVE" -C "$STAGE_DIR"

rm -rf "$INSTALL_DIR"
mv "$STAGE_DIR" "$INSTALL_DIR"
rm -rf "$TMP_DIR"
trap - EXIT

if ! command -v mise >/dev/null 2>&1; then
  echo "mise not found; installing mise..."
  curl -fsSL https://mise.run | sh
  export PATH="$HOME/.local/bin:$HOME/.local/share/mise/shims:$PATH"
fi

export MISE_CEILING_PATHS="$INSTALL_DIR"
mise trust "$INSTALL_DIR/fleet/mise.toml" >/dev/null 2>&1 || true
if [ "$(uname -s)" = "Darwin" ] && [ "$(uname -m)" = "x86_64" ]; then
  echo "Note: pingdotgg/t3code does not publish a native macOS x64 t3 host binary; skipping mise t3 install." >&2
  mise install -C "$INSTALL_DIR/fleet" bun http:devtunnel
  exec mise exec -C "$INSTALL_DIR/fleet" bun http:devtunnel -- bun "$INSTALL_DIR/fleet/onboard.ts" \
    --mode ssh \
    --default-access "$ACCESS_POLICY" \
    --keys-url "$KEYS_URL" \
    --keys-signing-key "$SIGNING_PUBKEY" \
    --keys-interval-hours "$SYNC_INTERVAL_HOURS" \
    "$@"
else
  mise install -C "$INSTALL_DIR/fleet" bun http:devtunnel github:pingdotgg/t3code
  exec mise exec -C "$INSTALL_DIR/fleet" -- bun "$INSTALL_DIR/fleet/onboard.ts" \
    --mode ssh \
    --default-access "$ACCESS_POLICY" \
    --keys-url "$KEYS_URL" \
    --keys-signing-key "$SIGNING_PUBKEY" \
    --keys-interval-hours "$SYNC_INTERVAL_HOURS" \
    "$@"
fi
