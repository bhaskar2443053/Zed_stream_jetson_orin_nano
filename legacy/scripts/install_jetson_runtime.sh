#!/usr/bin/env bash
set -euo pipefail

VENV="${ZED_STREAM_VENV:-$HOME/.venvs/zed-stream}"

if [[ "$(uname -m)" != "aarch64" ]]; then
  echo "Warning: this should be run on the Jetson, not on the x86_64 host." >&2
fi

if [[ ! -f /etc/nv_tegra_release ]]; then
  echo "Warning: /etc/nv_tegra_release was not found. Is JetPack installed?" >&2
fi

if [[ ! -f /usr/local/zed/get_python_api.py ]]; then
  cat >&2 <<'EOF'
ZED SDK is not installed or /usr/local/zed/get_python_api.py is missing.
Install the ZED SDK build that matches your JetPack/L4T version first.
EOF
  exit 1
fi

sudo apt update
sudo apt install -y \
  build-essential \
  ffmpeg \
  gstreamer1.0-libav \
  gstreamer1.0-plugins-bad \
  gstreamer1.0-plugins-base \
  gstreamer1.0-plugins-good \
  gstreamer1.0-plugins-ugly \
  gstreamer1.0-tools \
  libjpeg-dev \
  python3 \
  python3-opencv \
  python3-dev \
  python3-pip \
  python3-venv \
  v4l-utils \
  zlib1g-dev

python3 -m venv --system-site-packages "$VENV"
# shellcheck disable=SC1091
source "$VENV/bin/activate"

python -m pip install --upgrade pip setuptools wheel
python -m pip install --upgrade flask pillow

(
  cd /usr/local/zed
  python get_python_api.py
)

python - <<'PY'
import pyzed.sl as sl
print("ZED SDK:", sl.Camera.get_sdk_version())
PY

cat <<EOF
Runtime ready.

Activate it with:
  source "$VENV/bin/activate"
EOF
