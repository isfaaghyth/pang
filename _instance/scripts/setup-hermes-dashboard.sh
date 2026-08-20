#!/usr/bin/env bash
#
# setup-hermes-dashboard.sh - Provision and start the Hermes Web Dashboard service.
#
#   ./scripts/setup-hermes-dashboard.sh [--port 9119]
#
# This provisions systemd user unit `hermes-dashboard.service` to run the Hermes
# Web Dashboard locally on port 9119 (or configured port).

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"

# shellcheck source=scripts/lib-config.sh
source "$ROOT/scripts/lib-config.sh"
_load_config "$ROOT"

PORT="${1:-9119}"
HERMES_BIN="$(which hermes 2>/dev/null || echo "$HOME/.local/bin/hermes")"

did()  { printf '    \033[32mdone\033[0m  %s\n' "$1"; }
step() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }

step "Provisioning Hermes Web Dashboard on port $PORT"

if [ ! -x "$HERMES_BIN" ]; then
  echo "FATAL: hermes CLI binary not found at $HERMES_BIN" >&2
  exit 1
fi

SYSTEMD_DIR="$HOME/.config/systemd/user"
mkdir -p "$SYSTEMD_DIR"
UNIT_FILE="$SYSTEMD_DIR/hermes-dashboard.service"

cat > "$UNIT_FILE" <<EOF
[Unit]
Description=Hermes Agent Web Dashboard
After=network.target

[Service]
Type=simple
ExecStart=$HERMES_BIN dashboard --port $PORT --host 127.0.0.1
Restart=always
RestartSec=5
Environment=PATH=$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin

[Install]
WantedBy=default.target
EOF

did "wrote systemd unit -> $UNIT_FILE"

if command -v systemctl >/dev/null 2>&1; then
  systemctl --user daemon-reload
  systemctl --user enable hermes-dashboard.service
  systemctl --user restart hermes-dashboard.service
  did "started hermes-dashboard.service via systemd"
else
  echo "    NOTE: systemd not available on this host. Run manually:"
  echo "    $HERMES_BIN dashboard --port $PORT --host 127.0.0.1"
fi

echo
echo "✅ Hermes Web Dashboard setup complete!"
echo "   URL: http://127.0.0.1:$PORT"
echo "   Reverse proxy route: hermes.work.ghiath.id -> 127.0.0.1:$PORT"
