#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  sudo ./scripts/backup_local_sd_image.sh [DEVICE] [OUT_DIR]

Example:
  sudo ./scripts/backup_local_sd_image.sh \
    /dev/mmcblk0 \
    /media/bhaskar/Data/jetson-orin-nano-backups

Creates a compressed sparse raw image of a locally attached Jetson microSD card.
The backup reads only:
  - GPT/partition metadata
  - non-root Jetson boot/recovery partitions
  - used blocks from the ext4 APP/root partition

The output .img.zst is still directly flashable to another same-size-or-larger
card. Restore with scripts/restore_jetson_sd_image.sh or:
  zstd --long=31 -dc backup.img.zst | sudo dd of=/dev/mmcblk0 bs=16M conv=fsync status=progress

Environment:
  JETSON_BACKUP_STAGING_DIR=/tmp/jetson-sparse-backup
EOF
}

if [[ $# -gt 2 ]]; then
  usage >&2
  exit 2
fi

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run this script with sudo." >&2
  exit 1
fi

DEVICE="${1:-/dev/mmcblk0}"
OUT_DIR="${2:-/media/bhaskar/Data/jetson-orin-nano-backups}"
OWNER="${SUDO_USER:-bhaskar}"
STAMP="$(date +%Y%m%d_%H%M%S)"
BASE="jetson-orin-nano-zed-sparse-${STAMP}"
STAGING_DIR="${JETSON_BACKUP_STAGING_DIR:-/tmp/jetson-sparse-backup}"
SPARSE_IMAGE="${STAGING_DIR}/${BASE}.img"
IMAGE="${OUT_DIR}/${BASE}.img.zst"
MANIFEST="${OUT_DIR}/${BASE}.manifest.txt"
LOG="${OUT_DIR}/${BASE}.backup.log"
ZSTD="${ZSTD:-$(command -v zstd || true)}"
JQ="${JQ:-$(command -v jq || true)}"

if [[ -z "$ZSTD" && -x /home/bhaskar/anaconda3/bin/zstd ]]; then
  ZSTD=/home/bhaskar/anaconda3/bin/zstd
fi

if [[ -z "$JQ" && -x /home/bhaskar/anaconda3/bin/jq ]]; then
  JQ=/home/bhaskar/anaconda3/bin/jq
fi

if [[ -z "$ZSTD" || ! -x "$ZSTD" ]]; then
  echo "zstd not found." >&2
  exit 1
fi

if [[ -z "$JQ" || ! -x "$JQ" ]]; then
  echo "jq not found." >&2
  exit 1
fi

if [[ ! -b "$DEVICE" ]]; then
  echo "Not a block device: $DEVICE" >&2
  exit 1
fi

root_source="$(findmnt -n -o SOURCE / || true)"
if [[ "$root_source" == "$DEVICE"* ]]; then
  echo "Refusing to back up the device containing /: $DEVICE" >&2
  exit 1
fi

sector_size="$(blockdev --getss "$DEVICE")"
device_size="$(blockdev --getsize64 "$DEVICE")"
device_sectors=$((device_size / sector_size))
case "$(basename "$DEVICE")" in
  mmcblk*|nvme*n*) root_part="${DEVICE}p1" ;;
  *) root_part="${DEVICE}1" ;;
esac

if [[ ! -b "$root_part" ]]; then
  echo "Expected Jetson APP/root partition at $root_part" >&2
  exit 1
fi

if [[ "$(blkid -o value -s TYPE "$root_part" 2>/dev/null || true)" != "ext4" ]]; then
  echo "Expected $root_part to be ext4." >&2
  exit 1
fi

mkdir -p "$OUT_DIR" "$STAGING_DIR"

echo "Backup mode: sparse direct-flashable image"
echo "Target backup directory: $OUT_DIR"
echo "Source device:"
lsblk -o NAME,PATH,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS,MODEL,SERIAL,TRAN "$DEVICE"
echo
read -r -p "Type BACKUP $DEVICE to continue: " confirmation
if [[ "$confirmation" != "BACKUP $DEVICE" ]]; then
  echo "Aborted."
  exit 1
fi

root_mnt="$(findmnt -n -o TARGET "$root_part" 2>/dev/null || true)"
temp_root_mnt=""
if [[ -z "$root_mnt" ]]; then
  temp_root_mnt="$(mktemp -d)"
  if mount -o ro "$root_part" "$temp_root_mnt"; then
    root_mnt="$temp_root_mnt"
  else
    rmdir "$temp_root_mnt"
    temp_root_mnt=""
  fi
fi

partition_json="$(sfdisk --json "$DEVICE")"
first_lba="$(printf '%s' "$partition_json" | "$JQ" -r '.partitiontable.firstlba')"
last_lba="$(printf '%s' "$partition_json" | "$JQ" -r '.partitiontable.lastlba')"
root_start="$(printf '%s' "$partition_json" | "$JQ" -r --arg node "$root_part" '.partitiontable.partitions[] | select(.node == $node) | .start')"

{
  echo "Backup type: sparse direct-flashable microSD image"
  echo "Created: $(date -Is)"
  echo "Source device: $DEVICE"
  echo "Staging directory: $STAGING_DIR"
  echo "Sparse staging image: $SPARSE_IMAGE"
  echo "Compressed image: $IMAGE"
  echo "Device bytes: $device_size"
  echo "Sector size: $sector_size"
  echo
  echo "== Host lsblk =="
  lsblk -o NAME,PATH,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS,MODEL,SERIAL,TRAN "$DEVICE"
  echo
  echo "== Host lsblk bytes =="
  lsblk -b -o NAME,PATH,SIZE,TYPE,FSTYPE,MOUNTPOINTS "$DEVICE"
  echo
  echo "== Partition table JSON =="
  printf '%s\n' "$partition_json"
  echo
  echo "== Partition table sfdisk =="
  sfdisk --dump "$DEVICE"
  echo
  echo "== Root filesystem =="
  dumpe2fs -h "$root_part" 2>/dev/null | sed -n '1,80p' || true
  echo
  echo "== Jetson root metadata from mounted card =="
  if [[ -n "$root_mnt" ]]; then
    echo "Root mount: $root_mnt"
    echo
    echo "-- /etc/nv_tegra_release --"
    cat "$root_mnt/etc/nv_tegra_release" 2>/dev/null || true
    echo
    echo "-- stream service --"
    cat "$root_mnt/etc/systemd/system/zed-mjpeg-tcp-stream.service" 2>/dev/null || true
    echo
    echo "-- stream defaults --"
    cat "$root_mnt/etc/default/zed-mjpeg-tcp-stream" 2>/dev/null || true
  else
    echo "Root partition is not mounted."
  fi
} > "$MANIFEST"

echo "Unmounting mounted partitions from $DEVICE" | tee -a "$LOG"
while read -r part mountpoint; do
  if [[ "$part" != "$DEVICE" && -n "${mountpoint:-}" ]]; then
    echo "Unmounting $part from $mountpoint" | tee -a "$LOG"
    umount "$part"
  fi
done < <(lsblk -nrpo NAME,MOUNTPOINT "$DEVICE")
if [[ -n "$temp_root_mnt" && -d "$temp_root_mnt" ]]; then
  rmdir "$temp_root_mnt" 2>/dev/null || true
fi

sync
echo "Creating sparse staging image: $SPARSE_IMAGE" | tee -a "$LOG"
truncate -s "$device_size" "$SPARSE_IMAGE"

copy_region() {
  local input="$1"
  local offset_bytes="$2"
  local label="$3"
  echo "Copying $label at byte offset $offset_bytes" | tee -a "$LOG"
  dd if="$input" of="$SPARSE_IMAGE" bs=16M oflag=seek_bytes seek="$offset_bytes" conv=notrunc status=progress 2>>"$LOG"
}

echo "Copying primary GPT/header area" | tee -a "$LOG"
dd if="$DEVICE" of="$SPARSE_IMAGE" bs="$sector_size" count="$first_lba" conv=notrunc status=none

backup_start=$((last_lba + 1))
backup_count=$((device_sectors - backup_start))
echo "Copying backup GPT/header area" | tee -a "$LOG"
dd if="$DEVICE" of="$SPARSE_IMAGE" bs="$sector_size" skip="$backup_start" seek="$backup_start" count="$backup_count" conv=notrunc status=none

printf '%s' "$partition_json" \
  | "$JQ" -r --arg root "$root_part" '.partitiontable.partitions[] | select(.node != $root) | [.node, .start, .name] | @tsv' \
  | while IFS=$'\t' read -r node start name; do
      offset=$((start * sector_size))
      copy_region "$node" "$offset" "$name"
    done

root_offset=$((root_start * sector_size))
echo "Copying used APP/root ext4 blocks with e2image at byte offset $root_offset" | tee -a "$LOG"
e2image -rap -O "$root_offset" "$root_part" "$SPARSE_IMAGE" >>"$LOG" 2>&1

echo "Sparse staging usage:" | tee -a "$LOG"
du -h "$SPARSE_IMAGE" | tee -a "$LOG"

echo "Compressing sparse image to $IMAGE" | tee -a "$LOG"
"$ZSTD" -T0 -3 --long=31 "$SPARSE_IMAGE" -o "$IMAGE" >>"$LOG" 2>&1

sync
sha256sum "$IMAGE" > "${IMAGE}.sha256"
"$ZSTD" --long=31 -t "$IMAGE" >>"$LOG" 2>&1

rm -f "$SPARSE_IMAGE"
chown "$OWNER:$OWNER" "$IMAGE" "${IMAGE}.sha256" "$MANIFEST" "$LOG" 2>/dev/null || true

echo "Backup complete: $IMAGE" | tee -a "$LOG"
echo "Checksum: ${IMAGE}.sha256"
echo "Manifest: $MANIFEST"
