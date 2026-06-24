#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  write_l4t_signed_image_to_sd.sh LINUX_FOR_TEGRA_DIR DEVICE [STORAGE]

Example:
  CONFIRM=ERASE ./scripts/write_l4t_signed_image_to_sd.sh \
    "$HOME/nvidia/nvidia_sdk/JetPack_6.2.1_Linux_JETSON_ORIN_NANO_TARGETS/Linux_for_Tegra" \
    /dev/mmcblk0 \
    sdcard

This writes an existing signed Jetson Linux image set directly to an SD card.
It expects bootloader/signed/flash.xml.tmp and bootloader/system.img.raw to
already exist in the Linux_for_Tegra tree.
EOF
}

if [[ $# -lt 2 || $# -gt 3 ]]; then
  usage >&2
  exit 2
fi

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run this script as root." >&2
  exit 1
fi

L4T_DIR="$(cd "$1" && pwd)"
DEVICE="$2"
STORAGE="${3:-sdcard}"
PARSER="$L4T_DIR/tools/nvptparser.py"
BOOTLOADER_DIR="$L4T_DIR/bootloader"
SIGNED_DIR="$BOOTLOADER_DIR/signed"
FLASH_XML="$SIGNED_DIR/flash.xml.tmp"

if [[ ! -b "$DEVICE" ]]; then
  echo "Not a block device: $DEVICE" >&2
  exit 1
fi

if [[ ! -x "$PARSER" ]]; then
  echo "Missing parser: $PARSER" >&2
  exit 1
fi

if [[ ! -f "$FLASH_XML" ]]; then
  echo "Missing signed flash XML: $FLASH_XML" >&2
  exit 1
fi

if [[ ! -f "$BOOTLOADER_DIR/system.img.raw" ]]; then
  echo "Missing rootfs image: $BOOTLOADER_DIR/system.img.raw" >&2
  exit 1
fi

root_source="$(findmnt -n -o SOURCE / || true)"
if [[ "$root_source" == "$DEVICE"* ]]; then
  echo "Refusing to write the root filesystem device: $DEVICE" >&2
  exit 1
fi

if ! udevadm info --query=property --name="$DEVICE" | grep -q '^ID_DRIVE_FLASH_SD=1$'; then
  echo "Refusing to write non-SD-looking device: $DEVICE" >&2
  udevadm info --query=property --name="$DEVICE" | grep -E '^(DEVNAME|ID_|MMC_)' || true
  exit 1
fi

echo "Target device:"
lsblk -o NAME,MODEL,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS "$DEVICE"
echo
echo "Image source: $L4T_DIR"
echo "Partition XML: $FLASH_XML"
echo
echo "This will erase all data on $DEVICE."
if [[ "${CONFIRM:-}" != "ERASE" ]]; then
  read -r -p "Type ERASE to continue: " typed
  if [[ "$typed" != "ERASE" ]]; then
    echo "Aborted."
    exit 1
  fi
fi

partition_path() {
  local device="$1"
  local number="$2"
  case "$(basename "$device")" in
    mmcblk*|nvme*n*) echo "${device}p${number}" ;;
    *) echo "${device}${number}" ;;
  esac
}

mapfile -t PARTITIONS < <("$PARSER" "$FLASH_XML" "$STORAGE")

echo "Unmounting existing partitions"
while read -r part mountpoint; do
  if [[ "$part" != "$DEVICE" && -n "${mountpoint:-}" ]]; then
    umount "$part"
  fi
done < <(lsblk -nrpo NAME,MOUNTPOINT "$DEVICE")

swapoff --all || true
wipefs -a "$DEVICE"
sgdisk -Z "$DEVICE"
sgdisk -og "$DEVICE"

echo "Creating GPT partitions"
for part in "${PARTITIONS[@]}"; do
  eval "$part"
  if [[ "$part_name" == "master_boot_record" ]]; then
    continue
  fi
  sectors=$((part_size / 512))
  sgdisk \
    -n "${part_num}:0:+${sectors}" \
    -c "${part_num}:${part_name}" \
    -t "${part_num}:${part_type}" \
    "$DEVICE"
done

partprobe "$DEVICE" || true
udevadm settle
sleep 2

echo "Writing partition payloads"
for part in "${PARTITIONS[@]}"; do
  eval "$part"

  if [[ "$part_name" == "master_boot_record" ]]; then
    if [[ -n "$part_file" && -f "$SIGNED_DIR/$part_file" ]]; then
      dd conv=notrunc if="$SIGNED_DIR/$part_file" of="$DEVICE" bs="$part_size" count=1 status=none
    fi
    continue
  fi

  if [[ -z "$part_file" ]]; then
    continue
  fi

  target_file=""
  if [[ "$part_name" == "APP" ]]; then
    target_file="$BOOTLOADER_DIR/${part_file}.raw"
  elif [[ -e "$SIGNED_DIR/$part_file" ]]; then
    target_file="$SIGNED_DIR/$part_file"
  elif [[ -e "$BOOTLOADER_DIR/$part_file" ]]; then
    target_file="$BOOTLOADER_DIR/$part_file"
  fi

  if [[ -z "$target_file" || ! -f "$target_file" ]]; then
    echo "Missing payload for $part_name: $part_file" >&2
    exit 1
  fi

  part_dev="$(partition_path "$DEVICE" "$part_num")"
  echo "Writing $part_name from $target_file to $part_dev"
  dd if="$target_file" of="$part_dev" bs=16M conv=fsync status=progress
done

partprobe "$DEVICE" || true
udevadm settle
sleep 2

APP_DEV="$(partition_path "$DEVICE" 1)"
if [[ "${EXPAND_APP:-1}" != "0" ]]; then
  echo "Expanding APP partition to fill the SD card"
  parted -s "$DEVICE" resizepart 1 100%
  partprobe "$DEVICE" || true
  udevadm settle
  e2fsck -fy "$APP_DEV"
  resize2fs "$APP_DEV"
fi

sync
echo
echo "Final layout:"
lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,PARTLABEL,MOUNTPOINTS "$DEVICE"
echo "Done."

