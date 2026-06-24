#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  start_zed_udp_stream.sh RECEIVER_IP [PORT] [MODE]

Modes:
  rtpjpeg      Low-delay JPEG over RTP from the ZED raw UVC feed.
  rtph264      Lower bandwidth, low delay, software H.264 encode.
  mpegts-h264  H.264 over UDP MPEG-TS for easy ffplay viewing.
  raw          Lowest encode delay, very high LAN bandwidth. Default.

Environment:
  ZED_DEVICE=/dev/video0
  ZED_WIDTH=2560
  ZED_HEIGHT=720
  ZED_FPS=30
  ZED_BITRATE_KBPS=12000
EOF
}

if [[ $# -lt 1 || $# -gt 3 ]]; then
  usage >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/zed_v4l2_common.sh
source "$SCRIPT_DIR/zed_v4l2_common.sh"

RECEIVER_IP="$1"
PORT="${2:-5000}"
MODE="${3:-rtpjpeg}"
DEVICE="$(find_zed_video_device)"
WIDTH="${ZED_WIDTH:-2560}"
HEIGHT="${ZED_HEIGHT:-720}"
FPS="${ZED_FPS:-30}"
BITRATE="${ZED_BITRATE_KBPS:-12000}"

echo "Device: $DEVICE"
echo "Target: $RECEIVER_IP:$PORT"
echo "Mode: $MODE ${WIDTH}x${HEIGHT}@${FPS}"

case "$MODE" in
  rtpjpeg)
    exec gst-launch-1.0 -v \
      v4l2src device="$DEVICE" do-timestamp=true io-mode=2 ! \
      "video/x-raw,format=YUY2,width=${WIDTH},height=${HEIGHT},framerate=${FPS}/1" ! \
      queue max-size-buffers=1 leaky=downstream ! \
      videoconvert ! jpegenc quality=85 ! jpegparse ! \
      rtpjpegpay pt=26 ! \
      udpsink host="$RECEIVER_IP" port="$PORT" auto-multicast=true ttl-mc=1 sync=false async=false
    ;;
  rtph264)
    exec gst-launch-1.0 -v \
      v4l2src device="$DEVICE" do-timestamp=true io-mode=2 ! \
      "video/x-raw,format=YUY2,width=${WIDTH},height=${HEIGHT},framerate=${FPS}/1" ! \
      queue max-size-buffers=8 max-size-bytes=0 max-size-time=0 ! \
      videoconvert ! "video/x-raw,format=I420" ! \
      x264enc tune=zerolatency speed-preset=ultrafast bitrate="$BITRATE" key-int-max="$FPS" bframes=0 sliced-threads=true threads=6 rc-lookahead=0 sync-lookahead=0 vbv-buf-capacity=100 byte-stream=true ! \
      h264parse config-interval=-1 ! \
      rtph264pay config-interval=1 pt=96 ! \
      udpsink host="$RECEIVER_IP" port="$PORT" auto-multicast=true ttl-mc=1 sync=false async=false
    ;;
  mpegts-h264)
    exec gst-launch-1.0 -v \
      v4l2src device="$DEVICE" do-timestamp=true io-mode=2 ! \
      "video/x-raw,format=YUY2,width=${WIDTH},height=${HEIGHT},framerate=${FPS}/1" ! \
      queue max-size-buffers=8 max-size-bytes=0 max-size-time=0 ! \
      videoconvert ! "video/x-raw,format=I420" ! \
      x264enc tune=zerolatency speed-preset=ultrafast bitrate="$BITRATE" key-int-max="$FPS" bframes=0 sliced-threads=true threads=6 rc-lookahead=0 sync-lookahead=0 vbv-buf-capacity=100 byte-stream=true ! \
      h264parse config-interval=-1 ! \
      mpegtsmux alignment=7 ! \
      udpsink host="$RECEIVER_IP" port="$PORT" auto-multicast=true ttl-mc=1 sync=false async=false
    ;;
  raw)
    exec gst-launch-1.0 -v \
      v4l2src device="$DEVICE" do-timestamp=true io-mode=2 ! \
      "video/x-raw,format=YUY2,width=${WIDTH},height=${HEIGHT},framerate=${FPS}/1" ! \
      queue max-size-buffers=1 leaky=downstream ! \
      videoconvert ! "video/x-raw,format=UYVY" ! \
      rtpvrawpay pt=96 ! \
      udpsink host="$RECEIVER_IP" port="$PORT" auto-multicast=true ttl-mc=1 sync=false async=false
    ;;
  *)
    echo "Unknown mode: $MODE" >&2
    usage >&2
    exit 2
    ;;
esac
