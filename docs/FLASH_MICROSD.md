# Flashing And Restoring The Jetson microSD

This guide is for the 512 GB SanDisk microSD used with the Jetson Orin Nano
Developer Kit.

## 1. Identify The Card

Insert the microSD into the host and run:

```bash
lsblk -o NAME,PATH,SIZE,TYPE,FSTYPE,MOUNTPOINTS,MODEL,SERIAL,TRAN
```

Find the card by size and model. Example:

```text
/dev/mmcblk0  476.7G  disk
```

Do not continue until the device path is clear. The commands below erase the
target device.

## 2. Restore The Current Project Backup

Use this when you want the already-configured Jetson image with ZED SDK,
GStreamer, and the MJPEG stream service.

```bash
sudo ./scripts/restore_jetson_sd_image_fast.sh \
  backup/jetson-orin-nano-zed-sparse-20260623_144107.img.zst \
  /dev/mmcblk0
```

This is the recommended path for this project backup. It restores the sparse
image by writing only data extents instead of streaming the full 477 GiB card
image through `dd`.

Important: the saved image `jetson-orin-nano-zed-sparse-20260623_144107.img.zst`
was created before the `jetson-clocks.service` boot fix. After restoring this
specific image, apply the current service files from the repo or create a newer
backup from the already-fixed Jetson card.

Patch a restored card over Ethernet:

```bash
./scripts/deploy_mjpeg_tcp_stream_service.sh bhaskar@192.168.6.32
```

The script shows the device layout and requires this exact confirmation:

```text
RESTORE /dev/mmcblk0
```

After restore:

```bash
sync
udisksctl power-off -b /dev/mmcblk0
```

Insert the card into the Jetson, connect Ethernet and the ZED 2i, then power on.

## 3. Flash A JetPack SD-Card Image

Use this for NVIDIA/Stereolabs SD-card images such as `.zip`, `.img.xz`,
`.img.zst`, or `.img`.

```bash
./scripts/flash_micro_sd_image.sh /path/to/jetpack-sd-card-image.zip /dev/mmcblk0
```

The helper refuses `.iso` files. JetPack ISO media is for a USB installer, not
direct microSD flashing.

## 4. Write The Local SDK Manager Image

This host has a local JetPack 6.2.1 SDK Manager tree:

```text
/home/bhaskar/nvidia/nvidia_sdk/JetPack_6.2.1_Linux_JETSON_ORIN_NANO_TARGETS/Linux_for_Tegra
```

Write the signed image set directly to the microSD:

```bash
sudo CONFIRM=ERASE ./scripts/write_l4t_signed_image_to_sd.sh \
  /home/bhaskar/nvidia/nvidia_sdk/JetPack_6.2.1_Linux_JETSON_ORIN_NANO_TARGETS/Linux_for_Tegra \
  /dev/mmcblk0 \
  sdcard
```

This recreates the Jetson partition layout, writes the signed partition
payloads, and expands the root partition to fill the card.

## 5. First Boot Checks

On the Jetson:

```bash
hostname -I
cat /etc/nv_tegra_release
lsusb | grep -Ei 'zed|2b03|stereo'
gst-inspect-1.0 zedsrc
gst-inspect-1.0 nvjpegenc
```

Check the stream service:

```bash
nvpmodel -q
systemctl is-enabled jetson-clocks.service zed-mjpeg-tcp-stream.service
systemctl is-active jetson-clocks.service zed-mjpeg-tcp-stream.service
sudo systemctl status zed-mjpeg-tcp-stream.service
```

The expected performance state is `NV Power Mode: 25W` with both services
`enabled` and `active`. `jetson-clocks.service` is required for stable
`HD1080@30`; 25W mode alone can still allow latency to build.

On the receiver:

```bash
./scripts/receive_zed_mjpeg_tcp_stream.sh <jetson-ip> 5020 display
```

## 6. Create A New Backup Image

After changing the Jetson setup and confirming the stream works, shut the
Jetson down, move the microSD to the host, and create a directly flashable
offline backup. The backup uses sparse staging and copies only used rootfs
blocks plus Jetson boot/partition areas:

```bash
sudo ./scripts/backup_local_sd_image.sh \
  /dev/mmcblk0 \
  "$PWD/backup"
```

If the card must stay in the Jetson, a live SSH backup is also available:

```bash
./scripts/backup_jetson_sd_image.sh \
  bhaskar@192.168.6.32 \
  "$PWD/backup" \
  /dev/mmcblk0
```

If the Jetson does not have SSH keys configured, export `SSHPASS` first:

```bash
export SSHPASS='<jetson-ssh-password>'
```

The output files are:

```text
*.img.zst          compressed raw SD image
*.img.zst.sha256   checksum
*.manifest.txt     Jetson version, partition layout, and service status
```

For a perfectly clean filesystem image, shut down the Jetson, move the microSD
to the host, and image the card while it is unmounted. The SSH backup is useful
for convenience, but it is a live image.
