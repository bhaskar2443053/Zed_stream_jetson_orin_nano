#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  backup_jetson_sd_image.sh [JETSON_SSH] [OUT_DIR] [DEVICE]

Example:
  ./scripts/backup_jetson_sd_image.sh \
    bhaskar@192.168.6.32 \
    /media/bhaskar/Data/jetson-orin-nano-backups \
    /dev/mmcblk0

Creates a compressed raw image of the Jetson microSD over SSH.
Run this from the host machine with enough free disk space.

If SSH password login is required, export SSHPASS before running:
  export SSHPASS='your-ssh-password'

Notes:
  - The default device is /dev/mmcblk0.
  - For a perfectly clean filesystem image, shut down the Jetson and image the
    microSD from the host. This live backup is usually restorable, but it is
    taken while the root filesystem is mounted.
EOF
}

if [[ $# -gt 3 ]]; then
  usage >&2
  exit 2
fi

JETSON_SSH="${1:-bhaskar@192.168.6.32}"
OUT_DIR="${2:-/media/bhaskar/Data/jetson-orin-nano-backups}"
DEVICE="${3:-/dev/mmcblk0}"
SSH_BIN="${SSH_BIN:-ssh}"
SSH_OPTS="${SSH_OPTS:--o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null}"
ZSTD_BIN="${ZSTD_BIN:-zstd}"
STAMP="$(date +%Y%m%d_%H%M%S)"
BASE="jetson-orin-nano-zed-${STAMP}"
IMAGE_PATH="${OUT_DIR}/${BASE}.img.zst"
MANIFEST_PATH="${OUT_DIR}/${BASE}.manifest.txt"

mkdir -p "$OUT_DIR"

read -r -a SSH_OPTS_ARRAY <<< "$SSH_OPTS"
SSH_CMD=("$SSH_BIN")
if [[ -n "${SSHPASS:-}" ]]; then
  if ! command -v sshpass >/dev/null 2>&1; then
    echo "SSHPASS is set, but sshpass is not installed." >&2
    exit 1
  fi
  SSH_CMD=(sshpass -e "$SSH_BIN")
fi

ssh_run() {
  "${SSH_CMD[@]}" -n "${SSH_OPTS_ARRAY[@]}" "$JETSON_SSH" "$@"
}

ssh_run_stdin() {
  "${SSH_CMD[@]}" "${SSH_OPTS_ARRAY[@]}" "$JETSON_SSH" "$@"
}

ssh_sudo_run() {
  printf '%s\n' "$sudo_password" | ssh_run_stdin "sudo -S -p '' $1"
}

echo "Jetson: $JETSON_SSH"
echo "Device: $DEVICE"
echo "Output: $IMAGE_PATH"
echo

ssh_run "lsblk -o NAME,PATH,SIZE,TYPE,FSTYPE,MOUNTPOINTS '$DEVICE'"
echo
read -r -p "Type BACKUP $DEVICE to continue: " confirmation
if [[ "$confirmation" != "BACKUP $DEVICE" ]]; then
  echo "Aborted."
  exit 1
fi

read -r -s -p "Jetson sudo password: " sudo_password
echo

echo "Priming sudo on Jetson"
printf '%s\n' "$sudo_password" | ssh_run_stdin "sudo -S -p '' -v"

echo "Writing manifest"
{
  echo "Backup created: $(date -Is)"
  echo "Jetson SSH: $JETSON_SSH"
  echo "Device: $DEVICE"
  echo
  echo "== /etc/nv_tegra_release =="
  ssh_run "cat /etc/nv_tegra_release 2>/dev/null || true"
  echo
  echo "== Packages =="
  ssh_run "dpkg-query -W nvidia-l4t-core nvidia-l4t-gstreamer nvidia-l4t-jetson-multimedia-api 2>/dev/null || true"
  echo
  echo "== ZED SDK =="
  ssh_run "python3 - <<'PY' 2>/dev/null || true
import pyzed.sl as sl
print(sl.Camera.get_sdk_version())
PY"
  echo
  echo "== Block layout =="
  ssh_run "lsblk -o NAME,PATH,SIZE,TYPE,FSTYPE,MOUNTPOINTS '$DEVICE'"
  echo
  echo "== Partition table =="
  ssh_sudo_run "sfdisk --dump '$DEVICE'"
  echo
  echo "== Stream service =="
  ssh_run "systemctl is-enabled zed-mjpeg-tcp-stream.service 2>/dev/null || true; systemctl status zed-mjpeg-tcp-stream.service --no-pager -l 2>/dev/null || true"
} > "$MANIFEST_PATH"

echo "Streaming compressed raw image. This can take a long time for a 512 GB card."
printf '%s\n' "$sudo_password" \
  | ssh_run_stdin "sudo -S -p '' dd if='$DEVICE' bs=16M iflag=fullblock status=progress" \
  | "$ZSTD_BIN" -T0 -3 --long=31 -o "$IMAGE_PATH"

sha256sum "$IMAGE_PATH" > "${IMAGE_PATH}.sha256"
sync

echo
echo "Backup complete:"
echo "  $IMAGE_PATH"
echo "  ${IMAGE_PATH}.sha256"
echo "  $MANIFEST_PATH"
