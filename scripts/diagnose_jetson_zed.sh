#!/usr/bin/env bash
set -euo pipefail

echo "== Platform =="
uname -a
if [[ -f /etc/nv_tegra_release ]]; then
  cat /etc/nv_tegra_release
else
  echo "/etc/nv_tegra_release not found"
fi

echo
echo "== L4T packages =="
dpkg-query -W 'nvidia-l4t-core' 'nvidia-jetpack' 2>/dev/null || true

echo
echo "== USB devices =="
lsusb | grep -Ei 'stereo|zed|2b03' || {
  echo "No Stereolabs/ZED USB device found in lsusb output"
  lsusb
}

echo
echo "== ZED SDK =="
if [[ -x /usr/local/zed/tools/ZED_Diagnostic ]]; then
  /usr/local/zed/tools/ZED_Diagnostic --help >/dev/null 2>&1 || true
  echo "ZED_Diagnostic exists at /usr/local/zed/tools/ZED_Diagnostic"
else
  echo "ZED_Diagnostic not found"
fi

if python3 - <<'PY' 2>/dev/null
import pyzed.sl as sl
print(sl.Camera.get_sdk_version())
PY
then
  :
else
  echo "pyzed is not importable with system python3"
fi

