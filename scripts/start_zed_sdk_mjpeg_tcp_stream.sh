#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  start_zed_sdk_mjpeg_tcp_stream.sh [PORT]

Streams one merged side-by-side ZED SDK frame over TCP multipart MJPEG.
This avoids RTP/JPEG's 2040-pixel width limit and keeps each stereo pair
inside one network stream.

Environment:
  BIND_HOST=0.0.0.0
  ZED_CAMERA_RESOLUTION=1   # 1=HD1080, 3=HD720
  ZED_WIDTH=3840
  ZED_HEIGHT=1080
  ZED_FPS=30
  ZED_JPEG_QUALITY=85
  ZED_AEC_AGC=false
  ZED_EXPOSURE=80
  ZED_GAIN=60
  ZED_WB_AUTO=false
  ZED_WB_TEMPERATURE=4600
EOF
}

if [[ $# -gt 1 ]]; then
  usage >&2
  exit 2
fi

PORT="${1:-5020}"
BIND_HOST="${BIND_HOST:-0.0.0.0}"
CAMERA_RESOLUTION="${ZED_CAMERA_RESOLUTION:-1}"
WIDTH="${ZED_WIDTH:-3840}"
HEIGHT="${ZED_HEIGHT:-1080}"
FPS="${ZED_FPS:-30}"
QUALITY="${ZED_JPEG_QUALITY:-85}"
AEC_AGC="${ZED_AEC_AGC:-false}"
EXPOSURE="${ZED_EXPOSURE:-80}"
GAIN="${ZED_GAIN:-60}"
WB_AUTO="${ZED_WB_AUTO:-false}"
WB_TEMPERATURE="${ZED_WB_TEMPERATURE:-4600}"
GST_LAUNCH="${GST_LAUNCH:-/usr/bin/gst-launch-1.0}"

echo "ZED SDK merged MJPEG stream"
echo "Listen: ${BIND_HOST}:${PORT}"
echo "Mode: ${WIDTH}x${HEIGHT}@${FPS}, quality=${QUALITY}, camera-resolution=${CAMERA_RESOLUTION}"
echo "Camera controls: aec-agc=${AEC_AGC}, exposure=${EXPOSURE}, gain=${GAIN}, wb-auto=${WB_AUTO}, wb-temp=${WB_TEMPERATURE}"

exec "$GST_LAUNCH" -e -v \
  zedsrc camera-resolution="$CAMERA_RESOLUTION" camera-fps="$FPS" stream-type=5 depth-mode=0 do-timestamp=true sdk-verbose=1 \
    ctrl-aec-agc="$AEC_AGC" ctrl-exposure="$EXPOSURE" ctrl-gain="$GAIN" \
    ctrl-whitebalance-auto="$WB_AUTO" ctrl-whitebalance-temperature="$WB_TEMPERATURE" ! \
  queue leaky=downstream max-size-buffers=1 max-size-bytes=0 max-size-time=0 ! \
  autovideoconvert ! "video/x-raw,format=BGRx,width=${WIDTH},height=${HEIGHT},framerate=${FPS}/1" ! \
  nvvidconv compute-hw=2 ! "video/x-raw(memory:NVMM),format=I420,width=${WIDTH},height=${HEIGHT},framerate=${FPS}/1" ! \
  nvjpegenc quality="$QUALITY" ! "image/jpeg,framerate=${FPS}/1" ! \
  queue leaky=downstream max-size-buffers=1 max-size-bytes=0 max-size-time=0 ! \
  multipartmux boundary=zedframe ! \
  tcpserversink host="$BIND_HOST" port="$PORT" sync=false async=false qos=true max-lateness=0 \
    sync-method=latest recover-policy=none enable-last-sample=false
