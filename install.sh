#!/usr/bin/env bash
# Quick install of MongoDB Access Admin on your own computer (Linux or macOS).
#
#   curl -fsSL https://raw.githubusercontent.com/adamhalvars/mongo-access-admin/main/install.sh | bash
#
# Options (after "bash -s --" when piped from curl):
#   --dir DIR        Where to put the app (default ~/mongo-access-admin)
#   --no-start       Install only, do not start the app
#   --network        Make it reachable from other computers: HTTPS on port 8443 with sign-in.
#                    Saved in .env next to the program.
#   --version TAG    A specific release, e.g. v1.1.0 (default: the latest)
#   --server         Install as a systemd service on Debian/Ubuntu instead (runs deploy-install.sh
#                    from the same release with sudo). Options after --server are passed on,
#                    e.g. --server --hostnames "10.0.0.5"
#
# Downloads one program file from the GitHub release and checks its SHA-256 checksum.
# To download from an internal mirror instead, set MAA_DOWNLOAD_URL to a folder that holds
# the release files (the program files, deploy-install.sh and SHA256SUMS.txt).
# It needs no Node.js, npm or Git. Run it again to update; connections.json,
# audit-log.jsonl and .env are kept.
set -euo pipefail

REPO=adamhalvars/mongo-access-admin
INSTALL_DIR="${INSTALL_DIR:-$HOME/mongo-access-admin}"
VERSION="${MAA_VERSION:-latest}"
START=1
NETWORK=0
SERVER=0
SERVER_ARGS=()

while [ $# -gt 0 ]; do
  case "$1" in
    --dir) INSTALL_DIR="$2"; shift 2 ;;
    --no-start) START=0; shift ;;
    --network) NETWORK=1; shift ;;
    --version) VERSION="$2"; shift 2 ;;
    --server) SERVER=1; shift; SERVER_ARGS=("$@"); break ;;
    -h|--help) sed -n '2,20p' "$0" 2>/dev/null | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option: $1"; exit 1 ;;
  esac
done

log() { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mNote:\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mError:\033[0m %s\n' "$*" >&2; exit 1; }

# ---------- 1. Which file ----------
case "$(uname -s)" in
  Linux) os=linux ;;
  Darwin) os=macos ;;
  *) die "Unsupported system $(uname -s). On Windows, use install.ps1." ;;
esac
case "$(uname -m)" in
  x86_64|amd64) arch=x64 ;;
  aarch64|arm64) arch=arm64 ;;
  *) die "Unsupported processor $(uname -m)." ;;
esac
[ "$os-$arch" = "macos-x64" ] && die "There is no build for Intel Macs, only for Apple silicon (M1 and newer)."
ASSET="mongo-access-admin-$os-$arch"

if [ -n "${MAA_DOWNLOAD_URL:-}" ]; then
  BASE="${MAA_DOWNLOAD_URL%/}"
elif [ "$VERSION" = latest ]; then
  BASE="https://github.com/$REPO/releases/latest/download"
else
  BASE="https://github.com/$REPO/releases/download/$VERSION"
fi

download() { # download URL FILE
  if command -v curl >/dev/null; then curl -fsSL --retry 3 -o "$2" "$1"
  elif command -v wget >/dev/null; then wget -q -O "$2" "$1"
  else die "Neither curl nor wget is installed."
  fi
}
sha256() {
  if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Downloads a file from the release into $TMP and checks it against SHA256SUMS.txt.
fetch_checked() { # fetch_checked NAME
  download "$BASE/$1" "$TMP/$1" || die "Could not download $BASE/$1"
  local expected actual
  expected=$(awk -v f="$1" '$2 == f || $2 == "*"f {print $1}' "$TMP/SHA256SUMS.txt")
  [ -n "$expected" ] || die "SHA256SUMS.txt has no checksum for $1."
  actual=$(sha256 "$TMP/$1")
  [ "$actual" = "$expected" ] || die "Checksum mismatch for $1 (expected $expected, got $actual). Nothing was installed."
}

log "Downloading $ASSET ($VERSION)"
download "$BASE/SHA256SUMS.txt" "$TMP/SHA256SUMS.txt" || die "Could not download $BASE/SHA256SUMS.txt"
fetch_checked "$ASSET"
chmod 755 "$TMP/$ASSET"
log "Checksum OK"

# ---------- 2a. Server install ----------
if [ "$SERVER" -eq 1 ]; then
  [ "$os" = linux ] || die "--server is for Debian/Ubuntu servers."
  fetch_checked deploy-install.sh
  SUDO=""
  [ "$(id -u)" -ne 0 ] && SUDO=sudo
  log "Installing as a systemd service"
  $SUDO bash "$TMP/deploy-install.sh" --binary "$TMP/$ASSET" "${SERVER_ARGS[@]}"
  exit $?
fi

# ---------- 2b. Local install ----------
mkdir -p "$INSTALL_DIR"
BIN="$INSTALL_DIR/mongo-access-admin"
# mv replaces the file even while an older version is running.
mv -f "$TMP/$ASSET" "$BIN"

# Earlier versions were a git clone run with Node.js. The data files stay where they are and
# the new program uses them; the old source files are no longer used.
if [ -f "$INSTALL_DIR/server.js" ]; then
  warn "$INSTALL_DIR still has files from the earlier Node.js version (server.js, node_modules and so on)."
  echo "      They are no longer used and can be deleted. Keep connections.json, audit-log.jsonl,"
  echo "      app-users.json, .env and the tls folder: those are your data and settings."
fi

ENV_FILE="$INSTALL_DIR/.env"
if [ "$NETWORK" -eq 1 ]; then
  if [ -f "$ENV_FILE" ] && grep -q '^HOST=' "$ENV_FILE"; then
    log "Keeping the existing HOST setting in $ENV_FILE"
  else
    # The app puts this computer's own IP addresses in the certificate by itself.
    log "Turning on network access (saved in $ENV_FILE)"
    {
      echo "# Network access: HTTPS on port 8443 with sign-in. Remove this line to go back to 127.0.0.1:3000."
      echo "HOST=0.0.0.0"
    } >> "$ENV_FILE"
  fi
fi
network_on=0
[ -f "$ENV_FILE" ] && grep -q '^HOST=0.0.0.0' "$ENV_FILE" && network_on=1
if [ "$network_on" -eq 1 ] && ! command -v openssl >/dev/null; then
  warn "openssl was not found. It is needed once, to create the self-signed HTTPS certificate. Install it with your package manager."
fi

local_ips() { # IPv4 addresses on the network, one per line
  if command -v ip >/dev/null; then
    ip -4 -o addr show scope global | awk '$2 !~ /^(docker|br-|veth|virbr)/ {print $4}' | cut -d/ -f1
  else
    ipconfig getifaddr en0 2>/dev/null || true
  fi
}

echo
log "Done. MongoDB Access Admin is $BIN"
echo "    Start it later with:  $BIN"
if [ "$network_on" -eq 1 ]; then
  for ip in $(local_ips); do
    echo "    Then open:            https://$ip:8443"
  done
  echo "    The certificate is self-signed, so the browser warns the first time."
  echo "    First time: create the admin account with the setup code printed when the app starts."
  echo "    If it cannot be reached, open the port in the firewall (e.g. sudo ufw allow 8443/tcp)."
else
  echo "    Then open:            http://127.0.0.1:3000"
fi
echo "    Accounts:             $BIN help"
echo "    Update:               run this installer again"

if [ "$START" -eq 1 ]; then
  echo
  log "Starting (press Ctrl+C to stop)"
  cd "$INSTALL_DIR"
  trap - EXIT; rm -rf "$TMP"
  exec "$BIN"
fi
