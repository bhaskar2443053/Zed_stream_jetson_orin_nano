#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  flash_micro_sd_image.sh IMAGE DEVICE

Examples:
  flash_micro_sd_image.sh JP62-orin-nano-sd-card-image.zip /dev/mmcblk0
  flash_micro_sd_image.sh jetpack.img.xz /dev/mmcblk0
  flash_micro_sd_image.sh jetson-orin-nano-zed.img.zst /dev/mmcblk0

Only use this for JetPack SD-card images or raw backups:
  .zip, .img.zst, .img.xz, .img.
Do not use it for JetPack 7.2 .iso files; those must be written to a USB installer.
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

if [[ "$IMAGE" == *.iso ]]; then
  echo "Refusing to flash an ISO to microSD. JetPack ISO media is for a USB installer." >&2
  exit 1
fi

if [[ ! -b "$DEVICE" ]]; then
  echo "Not a block device: $DEVICE" >&2
  exit 1
fi

root_source="$(findmnt -n -o SOURCE / || true)"
if [[ "$root_source" == "$DEVICE"* ]]; then
  echo "Refusing to flash the device that contains the root filesystem: $DEVICE" >&2
  exit 1
fi

echo "Target device:"
lsblk -o NAME,MODEL,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS "$DEVICE"
echo
echo "This will erase all data on $DEVICE."
read -r -p "Type ERASE $DEVICE to continue: " confirmation
if [[ "$confirmation" != "ERASE $DEVICE" ]]; then
  echo "Aborted."
  exit 1
fi

echo "Unmounting mounted partitions on $DEVICE"
while read -r partition mountpoint; do
  if [[ -n "${mountpoint:-}" ]]; then
    sudo umount "$partition"
  fi
done < <(lsblk -nrpo NAME,MOUNTPOINT "$DEVICE")

write_stream() {
  sudo dd of="$DEVICE" bs=16M conv=fsync status=progress
}

case "$IMAGE" in
  *.zip)
    member="$(unzip -Z1 "$IMAGE" | grep -Ei '\.img$' | head -n 1 || true)"
    if [[ -z "$member" ]]; then
      echo "No .img member found inside $IMAGE" >&2
      exit 1
    fi
    echo "Writing $member from $IMAGE to $DEVICE"
    unzip -p "$IMAGE" "$member" | write_stream
    ;;
  *.img.xz|*.xz)
    echo "Writing decompressed $IMAGE to $DEVICE"
    xzcat "$IMAGE" | write_stream
    ;;
  *.img.zst|*.zst)
    echo "Writing decompressed $IMAGE to $DEVICE"
    zstd --long=31 -dc "$IMAGE" | write_stream
    ;;
  *.img)
    echo "Writing $IMAGE to $DEVICE"
    sudo dd if="$IMAGE" of="$DEVICE" bs=16M conv=fsync status=progress
    ;;
  *)
    echo "Unsupported image type: $IMAGE" >&2
    usage >&2
    exit 1
    ;;
esac

sync
echo "Flash complete. Eject the card before removing it."
