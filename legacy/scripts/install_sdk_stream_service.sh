#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="${ZED_STREAM_APP_DIR:-/opt/zed_stream}"
VENV="${ZED_STREAM_VENV:-$HOME/.venvs/zed-stream}"
SERVICE_USER="${ZED_STREAM_USER:-${SUDO_USER:-$(id -un)}}"
SERVICE_FILE="/etc/systemd/system/zed-sdk-stream.service"

if [[ ! -x "$VENV/bin/python" ]]; then
  echo "Python environment not found at $VENV. Run ./scripts/install_jetson_runtime.sh first." >&2
  exit 1
fi

sudo mkdir -p "$APP_DIR"
sudo install -m 755 "$ROOT_DIR/zed_sdk_stream_sender.py" "$APP_DIR/zed_sdk_stream_sender.py"

tmp_service="$(mktemp)"
sed \
  -e "s#__APP_DIR__#$APP_DIR#g" \
  -e "s#__VENV__#$VENV#g" \
  -e "s#__USER__#$SERVICE_USER#g" \
  "$ROOT_DIR/systemd/zed-sdk-stream.service.in" > "$tmp_service"

sudo install -m 644 "$tmp_service" "$SERVICE_FILE"
rm -f "$tmp_service"

sudo usermod -aG video,plugdev "$SERVICE_USER" || true
sudo systemctl daemon-reload
sudo systemctl enable zed-sdk-stream.service
sudo systemctl restart zed-sdk-stream.service

echo "Service installed: zed-sdk-stream.service"
echo "Receiver: python zed_sdk_stream_receiver.py --ip-address <jetson-ip>:30000"

