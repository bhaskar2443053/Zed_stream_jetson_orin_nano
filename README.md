# Jetson Orin Nano + ZED 2i Stereo Stream

This project contains the working setup for a Jetson Orin Nano Developer Kit
reading a ZED 2i stereo camera and streaming a low-latency stereo view to a
non-CUDA machine on the same Ethernet network.

## Current Working Version

The selected transport is a single merged TCP multipart MJPEG stream:

```text
ZED 2i
  -> ZED SDK zedsrc, HD1080@30, side-by-side stereo
  -> 3840x1080 BGRA
  -> nvvidconv
  -> nvjpegenc
  -> multipartmux
  -> tcpserversink :5020
```

Why this version:

- It keeps left and right eyes inside one `3840x1080` JPEG frame, so network
  transport cannot mix mismatched stereo frames.
- It uses the Jetson JPEG hardware path through `nvjpegenc`.
- It works on a non-CUDA receiver with normal GStreamer JPEG decoding.
- It avoids Orin Nano's missing hardware H.264/H.265 encoder. Full
  `3840x1080@30` software H.264 did not hold 30 fps on this board.
- It runs with `jetson_clocks` locked at boot. 25W mode alone is not enough for
  stable low-latency `HD1080@30`.

Tested current hardware/software:

```text
Jetson IP:      192.168.6.32
Receiver IP:    192.168.6.2
Camera:         ZED 2i over USB 3
Jetson L4T:     36.4.4
ZED SDK:        5.4.0
Stream port:    5020/tcp
Resolution:     3840x1080 side-by-side
Frame rate:     30 fps
JPEG quality:   85
```

Camera controls are locked to prevent left/right color drift and exposure
flicker:

```text
auto exposure/gain: off
exposure:           80
gain:               60
auto white balance: off
white balance:      4600 K
```

## Run The Stream

On the Jetson:

```bash
/opt/zed-stream/start_zed_sdk_mjpeg_tcp_stream.sh 5020
```

On the receiver:

```bash
./scripts/receive_zed_mjpeg_tcp_stream.sh 192.168.6.32 5020 display
```

FPS test on the receiver:

```bash
./scripts/receive_zed_mjpeg_tcp_stream.sh 192.168.6.32 5020 fps
```

## Jetson Stream Service

The current image is set up to use:

```text
jetson-clocks.service
zed-mjpeg-tcp-stream.service
```

Manage it on the Jetson:

```bash
sudo systemctl restart zed-mjpeg-tcp-stream.service
sudo systemctl status zed-mjpeg-tcp-stream.service
sudo systemctl status jetson-clocks.service
journalctl -u zed-mjpeg-tcp-stream.service -f
```

`jetson-clocks.service` locks CPU, GPU, and memory clocks at boot. This is
required for stable `HD1080@30`; without it the stream may sit around 29 fps
and accumulate latency.

Boot-time checks:

```bash
nvpmodel -q
systemctl is-enabled jetson-clocks.service zed-mjpeg-tcp-stream.service
systemctl is-active jetson-clocks.service zed-mjpeg-tcp-stream.service
```

Expected:

```text
NV Power Mode: 25W
enabled
enabled
active
active
```

Configuration:

```text
/etc/default/zed-mjpeg-tcp-stream
```

Install or refresh the service from this repo on the Jetson:

```bash
./scripts/install_mjpeg_tcp_stream_service.sh
```

The installer also disables the older `zed-udp-stream.service` if it exists, so
that the old service cannot grab the camera before the MJPEG service starts.

## Receiver Notes

Use the system GStreamer binaries on the host. This avoids Conda's partial
GStreamer plugin set:

```bash
GST_LAUNCH=/usr/bin/gst-launch-1.0 \
  ./scripts/receive_zed_mjpeg_tcp_stream.sh 192.168.6.32 5020 display
```

Required receiver packages on Ubuntu:

```bash
sudo apt-get install -y \
  gstreamer1.0-tools \
  gstreamer1.0-plugins-base \
  gstreamer1.0-plugins-good \
  gstreamer1.0-plugins-bad \
  gstreamer1.0-libav
```

## Flash A MicroSD Card

For the detailed guide, see:

- [docs/FLASH_MICROSD.md](docs/FLASH_MICROSD.md)
- [docs/STREAMING_FIXES.md](docs/STREAMING_FIXES.md)

Quick restore from the saved sparse backup image:

```bash
sudo ./scripts/restore_jetson_sd_image_fast.sh \
  backup/jetson-orin-nano-zed-sparse-20260623_144107.img.zst \
  /dev/mmcblk0
```

Important: this saved image was created before the `jetson-clocks.service`
boot fix. After restoring it, apply the current service files from this repo or
create a newer backup from the already-fixed Jetson card.

Patch a restored card over Ethernet:

```bash
./scripts/deploy_mjpeg_tcp_stream_service.sh bhaskar@192.168.6.32
```

The fast restore stages the image as sparse, discards the target if supported,
and writes only data extents. Use `restore_jetson_sd_image.sh` only when you
need a plain full-card `dd` style restore.

Quick JetPack SD image flash:

```bash
./scripts/flash_micro_sd_image.sh /path/to/jetpack-sd-card-image.zip /dev/mmcblk0
```

Quick local SDK Manager signed-image flash:

```bash
sudo CONFIRM=ERASE ./scripts/write_l4t_signed_image_to_sd.sh \
  /home/bhaskar/nvidia/nvidia_sdk/JetPack_6.2.1_Linux_JETSON_ORIN_NANO_TARGETS/Linux_for_Tegra \
  /dev/mmcblk0 \
  sdcard
```

Always verify the target device with `lsblk` before flashing. Flashing erases
the target device.

## Backup The Current Jetson microSD

The current directly flashable backup is stored in this project:

```text
backup/jetson-orin-nano-zed-sparse-20260623_144107.img.zst
backup/jetson-orin-nano-zed-sparse-20260623_144107.img.zst.sha256
backup/jetson-orin-nano-zed-sparse-20260623_144107.manifest.txt
backup/jetson-orin-nano-zed-sparse-20260623_144107.backup.log
backup/README.md
```

This backup predates the `jetson-clocks.service` boot fix. The running Jetson
has been updated, but this image file will not include that change until a new
backup is created.

Verify it from the project root:

```bash
(cd backup && sha256sum -c jetson-orin-nano-zed-sparse-20260623_144107.img.zst.sha256)
```

To create a new backup over SSH from the host:

```bash
./scripts/backup_jetson_sd_image.sh \
  bhaskar@192.168.6.32 \
  "$PWD/backup" \
  /dev/mmcblk0
```

If SSH password login is required, export `SSHPASS` in the shell first. The
script still asks separately for the Jetson sudo password.

This creates:

```text
<name>.img.zst
<name>.img.zst.sha256
<name>.manifest.txt
```

The image is a raw compressed microSD image. It includes the boot partitions,
root filesystem, ZED SDK installation, GStreamer setup, service configuration,
and the current streaming scripts.

After applying new streaming fixes on the Jetson, create a new backup before
cloning more cards. The existing backup files are not modified automatically by
repo script changes.

For a directly flashable golden image, shut down the Jetson and image the
microSD from the host. This uses a sparse staging image, so it does not read
the empty space from the expanded 512 GB card:

```bash
sudo ./scripts/backup_local_sd_image.sh \
  /dev/mmcblk0 \
  "$PWD/backup"
```

The SSH backup script is kept for convenience, but the local offline image is
the recommended backup for cloning cards.

## Important Scripts

```text
scripts/start_zed_sdk_mjpeg_tcp_stream.sh   Jetson sender
scripts/receive_zed_mjpeg_tcp_stream.sh     Host receiver
scripts/install_mjpeg_tcp_stream_service.sh Install Jetson sender service
scripts/deploy_mjpeg_tcp_stream_service.sh  Deploy current service files over SSH
systemd/jetson-clocks.service               Lock Jetson clocks at boot
scripts/backup_local_sd_image.sh            Back up locally attached SD card
scripts/backup_jetson_sd_image.sh           Back up Jetson SD over SSH
scripts/restore_jetson_sd_image_fast.sh     Fast restore sparse backup image
scripts/restore_jetson_sd_image.sh          Restore compressed raw SD image
scripts/flash_micro_sd_image.sh             Flash JetPack or raw image
scripts/write_l4t_signed_image_to_sd.sh     Write local SDK Manager L4T image
```

## Legacy Files

Older UDP/H.264, Python MJPEG, and native ZED SDK test scripts were moved to
`legacy/`. They are kept only for reference. The recommended and supported path
is the merged MJPEG TCP stream above.
