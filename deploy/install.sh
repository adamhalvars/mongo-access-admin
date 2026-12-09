#!/usr/bin/env bash
# Installs or updates MongoDB Access Admin as a systemd service on Debian/Ubuntu.
#
#   sudo ./deploy/install.sh [--binary FILE] [--port 8443] [--hostnames "mongoadmin.example.com,10.0.0.5"]
#
# The app is one program file. The script takes it from --binary, from dist/ next to this
# script (after "npm run build"), or downloads it from the latest GitHub release and checks
# its SHA-256 checksum. No Node.js or npm is installed on the server.
#
# Run it again with a newer version to update. Settings in /etc/mongo-access-admin/env
# and data in /var/lib/mongo-access-admin are kept.
set -euo pipefail

APP_NAME=mongo-access-admin
APP_DIR=/opt/$APP_NAME
DATA_DIR=/var/lib/$APP_NAME
CONF_DIR=/etc/$APP_NAME
SVC_USER=mongoadmin
PORT=8443
HOSTNAMES=""
BINARY=""
REPO=adamhalvars/mongo-access-admin
VERSION="${MAA_VERSION:-latest}"

usage() {
  cat <<EOF
Usage: sudo $0 [--binary FILE] [--version TAG] [--port PORT] [--hostnames "name1,ip1,..."]

  --binary      The program file to install (mongo-access-admin-linux-x64 or -arm64).
                Default: dist/ next to this script, otherwise downloaded from GitHub.
  --version     Release to download when there is no --binary (default: the latest).
  --port        Port for HTTPS (default 8443). Only used on the first install.
  --hostnames   Extra host names / IP addresses for the self-signed certificate.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --binary) BINARY="$2"; shift 2 ;;
    --version) VERSION="$2"; shift 2 ;;
    --port) PORT="$2"; shift 2 ;;
    --hostnames) HOSTNAMES="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1"; usage; exit 1 ;;
  esac
done

log() { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mNote:\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mError:\033[0m %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "Run as root, for example: sudo $0"
command -v apt-get >/dev/null || die "This script supports Debian and Ubuntu (apt). See the README for other systems."
[[ "$PORT" =~ ^[0-9]+$ ]] && [ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ] || die "Invalid port: $PORT"
case "$(uname -m)" in
  x86_64|amd64) ARCH=x64 ;;
  aarch64|arm64) ARCH=arm64 ;;
  *) die "Unsupported processor $(uname -m)." ;;
esac
ASSET="mongo-access-admin-linux-$ARCH"
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ---------- 1. Packages ----------
# openssl creates the self-signed certificate; curl is used for downloading and the health check.
log "Installing required packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq ca-certificates curl openssl >/dev/null

# ---------- 2. The program file ----------
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
if [ -z "$BINARY" ] && [ -f "$SRC/../dist/$ASSET" ]; then
  BINARY="$SRC/../dist/$ASSET"
fi
if [ -z "$BINARY" ]; then
  if [ -n "${MAA_DOWNLOAD_URL:-}" ]; then base="${MAA_DOWNLOAD_URL%/}"
  elif [ "$VERSION" = latest ]; then base="https://github.com/$REPO/releases/latest/download"
  else base="https://github.com/$REPO/releases/download/$VERSION"; fi
  log "Downloading $ASSET ($VERSION)"
  curl -fsSL --retry 3 -o "$TMP/SHA256SUMS.txt" "$base/SHA256SUMS.txt" || die "Could not download $base/SHA256SUMS.txt"
  curl -fsSL --retry 3 -o "$TMP/$ASSET" "$base/$ASSET" || die "Could not download $base/$ASSET"
  (cd "$TMP" && grep -E "  \*?$ASSET\$" SHA256SUMS.txt | sha256sum -c --quiet -) || die "Checksum mismatch for $ASSET. Nothing was installed."
  log "Checksum OK"
  BINARY="$TMP/$ASSET"
fi
[ -f "$BINARY" ] || die "No such file: $BINARY"
"$BINARY" --version >/dev/null 2>&1 || die "$BINARY does not run on this server (wrong processor, or glibc older than 2.28?)."
log "Installing MongoDB Access Admin $("$BINARY" --version)"

# ---------- 3. Service user ----------
if ! id -u "$SVC_USER" >/dev/null 2>&1; then
  log "Creating system user $SVC_USER"
  useradd --system --home-dir "$DATA_DIR" --no-create-home --shell /usr/sbin/nologin "$SVC_USER"
fi

# ---------- 4. The app ----------
log "Copying the program to $APP_DIR"
install -d -m 755 "$APP_DIR"
# Earlier versions ran from source with Node.js; those files are no longer used.
rm -rf "$APP_DIR/node_modules" "$APP_DIR/public"
rm -f "$APP_DIR"/*.js "$APP_DIR"/package.json "$APP_DIR"/package-lock.json "$APP_DIR"/README.md
install -m 755 "$BINARY" "$APP_DIR/$APP_NAME.new"
mv -f "$APP_DIR/$APP_NAME.new" "$APP_DIR/$APP_NAME"
BIN="$APP_DIR/$APP_NAME"

# ---------- 5. Data and settings ----------
install -d -m 700 -o "$SVC_USER" -g "$SVC_USER" "$DATA_DIR"
install -d -m 750 -o root -g "$SVC_USER" "$CONF_DIR"
if [ ! -f "$CONF_DIR/env" ]; then
  log "Writing settings to $CONF_DIR/env"
  cat > "$CONF_DIR/env" <<EOF
# MongoDB Access Admin settings.
# Restart after changes: sudo systemctl restart $APP_NAME
HOST=0.0.0.0
PORT=$PORT
DATA_DIR=$DATA_DIR

# Sign-in with app accounts (required when listening on the network).
AUTH=on

# HTTPS: selfsigned (created automatically), files (your own certificate) or off (only behind a proxy).
TLS=selfsigned
# Extra host names / IP addresses for the self-signed certificate, comma separated.
# Delete $DATA_DIR/tls and restart to create a new certificate after changing this.
TLS_HOSTNAMES=$HOSTNAMES
# Your own certificate (TLS=files). The files must be readable by the user $SVC_USER.
#TLS_CERT_FILE=$CONF_DIR/cert.pem
#TLS_KEY_FILE=$CONF_DIR/key.pem

# Sessions
#SESSION_IDLE_MINUTES=60
#SESSION_MAX_HOURS=12

# When MongoDB's certificate is signed by an internal CA that the server trusts:
#NODE_OPTIONS=--use-system-ca
EOF
  chown root:"$SVC_USER" "$CONF_DIR/env"
  chmod 640 "$CONF_DIR/env"
else
  log "Keeping existing settings in $CONF_DIR/env"
fi
PORT=$(sed -n 's/^PORT=//p' "$CONF_DIR/env" | tail -1)
TLS_MODE=$(sed -n 's/^TLS=//p' "$CONF_DIR/env" | tail -1)

# ---------- 6. Command for app accounts ----------
cat > /usr/local/bin/$APP_NAME <<EOF
#!/bin/sh
# Manage app accounts for MongoDB Access Admin, e.g.:
#   sudo $APP_NAME list-users
#   sudo $APP_NAME reset-password <username>
#   sudo $APP_NAME add-user <username> admin|operator|viewer
set -e
[ "\$(id -u)" -eq 0 ] || { echo "Run with sudo: sudo $APP_NAME \$*"; exit 1; }
[ \$# -gt 0 ] || set -- help
case "\$1" in start) echo "The app runs as a service: sudo systemctl start $APP_NAME"; exit 1 ;; esac
set -a; . $CONF_DIR/env; set +a
cd $DATA_DIR
exec runuser -u $SVC_USER -- env DATA_DIR="\$DATA_DIR" $BIN "\$@"
EOF
chmod 755 /usr/local/bin/$APP_NAME

# ---------- 7. systemd ----------
CAPS=""
if [ "$PORT" -lt 1024 ]; then CAPS="CAP_NET_BIND_SERVICE"; fi
cat > /etc/systemd/system/$APP_NAME.service <<EOF
[Unit]
Description=MongoDB Access Admin
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$SVC_USER
Group=$SVC_USER
WorkingDirectory=$DATA_DIR
EnvironmentFile=$CONF_DIR/env
ExecStart=$BIN
Restart=on-failure
RestartSec=5
UMask=0077

# Hardening: the service can only write to its data directory.
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
ReadWritePaths=$DATA_DIR
PrivateTmp=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
RestrictSUIDSGID=yes
RestrictNamespaces=yes
RestrictRealtime=yes
LockPersonality=yes
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
SystemCallArchitectures=native
CapabilityBoundingSet=$CAPS
AmbientCapabilities=$CAPS

[Install]
WantedBy=multi-user.target
EOF

if [ "${SKIP_SYSTEMD:-0}" = "1" ] || ! command -v systemctl >/dev/null || [ ! -d /run/systemd/system ]; then
  warn "systemd is not running here, so the service was installed but not started."
  echo "    Start it manually: sudo -u $SVC_USER env \$(grep -v '^#' $CONF_DIR/env | xargs) $BIN"
  exit 0
fi

log "Starting the service"
systemctl daemon-reload
systemctl enable "$APP_NAME" >/dev/null 2>&1
systemctl restart "$APP_NAME"

scheme=https; [ "$TLS_MODE" = "off" ] && scheme=http
for _ in $(seq 1 30); do
  if curl -sk -o /dev/null "$scheme://127.0.0.1:$PORT/healthz"; then break; fi
  sleep 1
done
if ! curl -sk -o /dev/null "$scheme://127.0.0.1:$PORT/healthz"; then
  journalctl -u "$APP_NAME" -n 30 --no-pager || true
  die "The service did not start. See the log above (journalctl -u $APP_NAME)."
fi

# ---------- 8. Summary ----------
echo
log "MongoDB Access Admin is running"
for ip in $(hostname -I 2>/dev/null); do
  case "$ip" in *:*) continue ;; esac
  echo "    $scheme://$ip:$PORT"
done
echo "    $scheme://$(hostname -f 2>/dev/null || hostname):$PORT"
if [ "$TLS_MODE" = "selfsigned" ] && [ -f "$DATA_DIR/tls/cert.pem" ]; then
  echo
  echo "    The certificate is self-signed, so the browser warns the first time."
  echo "    Check that the fingerprint matches before you continue:"
  echo "    $(openssl x509 -in "$DATA_DIR/tls/cert.pem" -noout -fingerprint -sha256 | sed 's/^.*=/SHA-256 /')"
fi
if [ -f "$DATA_DIR/setup-code.txt" ]; then
  echo
  echo "    First time: create the admin account with this one-time setup code:"
  printf '    \033[1m%s\033[0m\n' "$(cat "$DATA_DIR/setup-code.txt")"
fi
if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
  echo
  warn "ufw is active. Open the port if needed: sudo ufw allow $PORT/tcp"
fi
echo
echo "    Settings:  $CONF_DIR/env"
echo "    Data:      $DATA_DIR"
echo "    Log:       journalctl -u $APP_NAME -f"
echo "    Accounts:  sudo $APP_NAME list-users | reset-password <user> | add-user <user> <role>"
