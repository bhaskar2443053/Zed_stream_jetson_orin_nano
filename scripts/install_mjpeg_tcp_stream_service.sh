#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

if [[ "$(uname -m)" != "aarch64" ]]; then
  echo "Warning: this installer is intended to run on the Jetson." >&2
fi

sudo install -d -m 0755 /opt/zed-stream
sudo install -m 0755 "$ROOT_DIR/scripts/start_zed_sdk_mjpeg_tcp_stream.sh" \
  /opt/zed-stream/start_zed_sdk_mjpeg_tcp_stream.sh
sudo install -m 0644 "$ROOT_DIR/systemd/zed-mjpeg-tcp-stream.default" \
  /etc/default/zed-mjpeg-tcp-stream
sudo install -m 0644 "$ROOT_DIR/systemd/zed-mjpeg-tcp-stream.service" \
  /etc/systemd/system/zed-mjpeg-tcp-stream.service
sudo install -m 0644 "$ROOT_DIR/systemd/jetson-clocks.service" \
  /etc/systemd/system/jetson-clocks.service

sudo systemctl daemon-reload
sudo systemctl disable --now zed-udp-stream.service 2>/dev/null || true
sudo systemctl enable jetson-clocks.service
sudo systemctl enable zed-mjpeg-tcp-stream.service

cat <<'EOF'
Installed zed-mjpeg-tcp-stream.service.
Installed jetson-clocks.service.
Disabled old zed-udp-stream.service if present.

Start or restart:
  sudo systemctl restart zed-mjpeg-tcp-stream.service

Status:
  sudo systemctl status zed-mjpeg-tcp-stream.service

Configuration:
  /etc/default/zed-mjpeg-tcp-stream
EOF
