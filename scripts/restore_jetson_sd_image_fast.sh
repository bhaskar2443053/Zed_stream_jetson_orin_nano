#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  sudo ./scripts/restore_jetson_sd_image_fast.sh IMAGE DEVICE

Example:
  sudo ./scripts/restore_jetson_sd_image_fast.sh \
    backup/jetson-orin-nano-zed-sparse-20260623_144107.img.zst \
    /dev/mmcblk0

Restores a sparse compressed Jetson microSD image by writing only data extents.
This is much faster than a plain dd restore for sparse images.

Environment:
  JETSON_FAST_RESTORE_STAGING_DIR=/tmp/jetson-fast-restore
  JETSON_FAST_RESTORE_KEEP_IMAGE=0
EOF
}

if [[ $# -ne 2 ]]; then
  usage >&2
  exit 2
fi

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run this script with sudo." >&2
  exit 1
fi

IMAGE="$1"
DEVICE="$2"
STAGING_DIR="${JETSON_FAST_RESTORE_STAGING_DIR:-/tmp/jetson-fast-restore}"
KEEP_IMAGE="${JETSON_FAST_RESTORE_KEEP_IMAGE:-0}"
ZSTD="${ZSTD:-$(command -v zstd || true)}"

if [[ -z "$ZSTD" && -x /home/bhaskar/anaconda3/bin/zstd ]]; then
  ZSTD=/home/bhaskar/anaconda3/bin/zstd
fi

if [[ ! -f "$IMAGE" ]]; then
  echo "Image not found: $IMAGE" >&2
  exit 1
fi

if [[ ! -b "$DEVICE" ]]; then
  echo "Not a block device: $DEVICE" >&2
  exit 1
fi

if [[ -z "$ZSTD" || ! -x "$ZSTD" ]]; then
  echo "zstd not found." >&2
  exit 1
fi

root_source="$(findmnt -n -o SOURCE / || true)"
if [[ "$root_source" == "$DEVICE"* ]]; then
  echo "Refusing to restore over the device that contains /: $DEVICE" >&2
  exit 1
fi

mkdir -p "$STAGING_DIR"
base="$(basename "$IMAGE")"
base="${base%.zst}"
SPARSE_IMAGE="$STAGING_DIR/$base"

echo "Target device:"
lsblk -o NAME,MODEL,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS "$DEVICE"
echo
echo "Image: $IMAGE"
echo "Sparse staging image: $SPARSE_IMAGE"
echo "This will erase all data on $DEVICE."
read -r -p "Type RESTORE $DEVICE to continue: " confirmation
if [[ "$confirmation" != "RESTORE $DEVICE" ]]; then
  echo "Aborted."
  exit 1
fi

echo "Unmounting mounted partitions on $DEVICE"
while read -r partition mountpoint; do
  if [[ "$partition" != "$DEVICE" && -n "${mountpoint:-}" ]]; then
    umount "$partition"
  fi
done < <(lsblk -nrpo NAME,MOUNTPOINT "$DEVICE")

echo "Creating sparse staging image"
rm -f "$SPARSE_IMAGE"
"$ZSTD" --long=31 -d --sparse "$IMAGE" -o "$SPARSE_IMAGE"

image_size="$(stat -c '%s' "$SPARSE_IMAGE")"
device_size="$(blockdev --getsize64 "$DEVICE")"
if (( image_size > device_size )); then
  echo "Image is larger than target device: $image_size > $device_size" >&2
  exit 1
fi

echo "Sparse staging disk usage:"
du -h "$SPARSE_IMAGE"

echo "Discarding target before sparse copy, if supported"
if blkdiscard -f "$DEVICE" 2>/tmp/jetson-fast-restore.blkdiscard.err; then
  echo "Target discard complete."
else
  echo "Warning: blkdiscard is not supported by this card/reader." >&2
  echo "Proceeding with extent copy; unwritten image holes will not be explicitly zeroed." >&2
  cat /tmp/jetson-fast-restore.blkdiscard.err >&2 || true
fi
rm -f /tmp/jetson-fast-restore.blkdiscard.err

echo "Copying only sparse data extents to $DEVICE"
python3 - "$SPARSE_IMAGE" "$DEVICE" <<'PY'
import errno
import os
import sys
import time

src_path, dst_path = sys.argv[1], sys.argv[2]
src_size = os.stat(src_path).st_size
chunk = 16 * 1024 * 1024
report_every = 256 * 1024 * 1024

src = os.open(src_path, os.O_RDONLY)
dst = os.open(dst_path, os.O_WRONLY)

total = 0
last_report = 0
start = time.monotonic()

try:
    offset = 0
    while offset < src_size:
        try:
            data_start = os.lseek(src, offset, os.SEEK_DATA)
        except OSError as exc:
            if exc.errno == errno.ENXIO:
                break
            raise
        if data_start >= src_size:
            break
        data_end = os.lseek(src, data_start, os.SEEK_HOLE)
        data_end = min(data_end, src_size)

        pos = data_start
        while pos < data_end:
            size = min(chunk, data_end - pos)
            data = os.pread(src, size, pos)
            if not data:
                raise RuntimeError(f"short read at offset {pos}")
            written = 0
            while written < len(data):
                n = os.pwrite(dst, data[written:], pos + written)
                if n == 0:
                    raise RuntimeError(f"short write at offset {pos + written}")
                written += n
            pos += len(data)
            total += len(data)

            if total - last_report >= report_every:
                elapsed = max(time.monotonic() - start, 0.001)
                rate = total / elapsed / (1024 * 1024)
                print(
                    f"wrote data extents: {total / (1024**3):.1f} GiB "
                    f"at {rate:.1f} MiB/s",
                    flush=True,
                )
                last_report = total

        offset = data_end

    os.fsync(dst)
finally:
    os.close(src)
    os.close(dst)

elapsed = max(time.monotonic() - start, 0.001)
print(
    f"extent copy complete: {total / (1024**3):.2f} GiB data written "
    f"in {elapsed:.1f}s",
    flush=True,
)
PY

sync
blockdev --rereadpt "$DEVICE" 2>/dev/null || true

if [[ "$KEEP_IMAGE" != "1" ]]; then
  rm -f "$SPARSE_IMAGE"
fi

echo "Fast restore complete. Eject the card before removing it."
