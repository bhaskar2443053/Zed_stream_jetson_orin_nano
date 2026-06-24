#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

sudo install -m 644 "$ROOT_DIR/systemd/zed-udp-stream.service" /etc/systemd/system/zed-udp-stream.service

if [[ ! -f /etc/default/zed-udp-stream ]]; then
  sudo install -m 644 "$ROOT_DIR/systemd/zed-udp-stream.default" /etc/default/zed-udp-stream
fi

sudo systemctl daemon-reload
sudo systemctl enable zed-udp-stream.service
sudo systemctl restart zed-udp-stream.service

echo "Service installed: zed-udp-stream.service"
echo "Config: /etc/default/zed-udp-stream"

