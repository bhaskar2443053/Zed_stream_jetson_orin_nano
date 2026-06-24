#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  deploy_mjpeg_tcp_stream_service.sh [USER@JETSON_HOST]

Default target:
  bhaskar@192.168.6.32

Copies the current MJPEG sender and systemd units to a Jetson, then enables:
  jetson-clocks.service
  zed-mjpeg-tcp-stream.service

If SSHPASS is set and sshpass is installed, it is used for SSH authentication.
The remote sudo prompt is still handled by sudo on the Jetson.
EOF
}

if [[ $# -gt 1 ]]; then
  usage >&2
  exit 2
fi

TARGET="${1:-bhaskar@192.168.6.32}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REMOTE_DIR="/tmp/zed-stream-deploy-$(date +%Y%m%d_%H%M%S)-$$"

ssh_cmd=(ssh -o StrictHostKeyChecking=accept-new)
scp_cmd=(scp -o StrictHostKeyChecking=accept-new)

if [[ -n "${SSHPASS:-}" ]]; then
  if ! command -v sshpass >/dev/null 2>&1; then
    echo "SSHPASS is set, but sshpass is not installed." >&2
    exit 1
  fi
  ssh_cmd=(sshpass -e "${ssh_cmd[@]}")
  scp_cmd=(sshpass -e "${scp_cmd[@]}")
fi

remote_dir_q="$(printf '%q' "$REMOTE_DIR")"

"${ssh_cmd[@]}" "$TARGET" "mkdir -p $remote_dir_q"
"${scp_cmd[@]}" \
  "$ROOT_DIR/scripts/start_zed_sdk_mjpeg_tcp_stream.sh" \
  "$ROOT_DIR/systemd/zed-mjpeg-tcp-stream.default" \
  "$ROOT_DIR/systemd/zed-mjpeg-tcp-stream.service" \
  "$ROOT_DIR/systemd/jetson-clocks.service" \
  "$TARGET:$REMOTE_DIR/"

read -r -d '' remote_script <<'REMOTE' || true
set -euo pipefail
trap 'rm -rf "$REMOTE_DIR"' EXIT

sudo install -d -m 0755 /opt/zed-stream
sudo install -m 0755 "$REMOTE_DIR/start_zed_sdk_mjpeg_tcp_stream.sh" \
  /opt/zed-stream/start_zed_sdk_mjpeg_tcp_stream.sh
sudo install -m 0644 "$REMOTE_DIR/zed-mjpeg-tcp-stream.default" \
  /etc/default/zed-mjpeg-tcp-stream
sudo install -m 0644 "$REMOTE_DIR/zed-mjpeg-tcp-stream.service" \
  /etc/systemd/system/zed-mjpeg-tcp-stream.service
sudo install -m 0644 "$REMOTE_DIR/jetson-clocks.service" \
  /etc/systemd/system/jetson-clocks.service

sudo systemctl daemon-reload
sudo systemctl disable --now zed-udp-stream.service 2>/dev/null || true
sudo systemctl enable jetson-clocks.service zed-mjpeg-tcp-stream.service
sudo systemctl restart jetson-clocks.service
sudo systemctl restart zed-mjpeg-tcp-stream.service

echo "--- enabled ---"
systemctl is-enabled jetson-clocks.service zed-mjpeg-tcp-stream.service
echo "--- active ---"
systemctl is-active jetson-clocks.service zed-mjpeg-tcp-stream.service
REMOTE

remote_script_q="$(printf '%q' "$remote_script")"
"${ssh_cmd[@]}" -tt "$TARGET" "REMOTE_DIR=$remote_dir_q bash -lc $remote_script_q"
