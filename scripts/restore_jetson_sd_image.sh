#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  restore_jetson_sd_image.sh IMAGE DEVICE

Example:
  ./scripts/restore_jetson_sd_image.sh \
    /media/bhaskar/Data/jetson-orin-nano-backups/jetson-orin-nano-zed.img.zst \
    /dev/mmcblk0

Restores a compressed raw Jetson microSD image to a local block device.
This erases the target device.
EOF
}

if [[ $# -ne 2 ]]; then
  usage >&2
  exit 2
fi

IMAGE="$1"
DEVICE="$2"

if [[ ! -f "$IMAGE" ]]; then
  echo "Image not found: $IMAGE" >&2
  exit 1
fi

if [[ ! -b "$DEVICE" ]]; then
  echo "Not a block device: $DEVICE" >&2
  exit 1
fi

root_source="$(findmnt -n -o SOURCE / || true)"
if [[ "$root_source" == "$DEVICE"* ]]; then
  echo "Refusing to restore over the device that contains /: $DEVICE" >&2
  exit 1
fi

echo "Target device:"
lsblk -o NAME,MODEL,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS "$DEVICE"
echo
echo "Image: $IMAGE"
echo "This will erase all data on $DEVICE."
read -r -p "Type RESTORE $DEVICE to continue: " confirmation
if [[ "$confirmation" != "RESTORE $DEVICE" ]]; then
  echo "Aborted."
  exit 1
fi

while read -r partition mountpoint; do
  if [[ "$partition" != "$DEVICE" && -n "${mountpoint:-}" ]]; then
    sudo umount "$partition"
  fi
done < <(lsblk -nrpo NAME,MOUNTPOINT "$DEVICE")

write_stream() {
  sudo dd of="$DEVICE" bs=16M conv=fsync status=progress
}

case "$IMAGE" in
  *.zst)
    zstd --long=31 -dc "$IMAGE" | write_stream
    ;;
  *.xz)
    xzcat "$IMAGE" | write_stream
    ;;
  *.gz)
    gzip -dc "$IMAGE" | write_stream
    ;;
  *.img)
    sudo dd if="$IMAGE" of="$DEVICE" bs=16M conv=fsync status=progress
    ;;
  *)
    echo "Unsupported image type: $IMAGE" >&2
    usage >&2
    exit 1
    ;;
esac

sync
echo "Restore complete. Eject the card before removing it."
