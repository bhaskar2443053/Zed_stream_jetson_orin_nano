#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/zed_v4l2_common.sh
source "$SCRIPT_DIR/zed_v4l2_common.sh"

DEVICE="$(find_zed_video_device)"

echo "Using video device: $DEVICE"
echo
v4l2-ctl -d "$DEVICE" --all || true
echo
v4l2-ctl -d "$DEVICE" --list-formats-ext

