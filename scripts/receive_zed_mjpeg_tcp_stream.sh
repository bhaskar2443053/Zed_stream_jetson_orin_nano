#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  receive_zed_mjpeg_tcp_stream.sh JETSON_IP [PORT] [MODE]

Modes:
  display  Show the merged stereo stream. Default.
  fps      Decode to fakesink and print FPS.

Environment:
  GST_LAUNCH=/usr/bin/gst-launch-1.0
EOF
}

if [[ $# -lt 1 || $# -gt 3 ]]; then
  usage >&2
  exit 2
fi

JETSON_IP="$1"
PORT="${2:-5020}"
MODE="${3:-display}"
GST_LAUNCH="${GST_LAUNCH:-/usr/bin/gst-launch-1.0}"

common=(
  tcpclientsrc "host=${JETSON_IP}" "port=${PORT}" !
  multipartdemux boundary=zedframe single-stream=true !
  queue leaky=downstream max-size-buffers=1 max-size-bytes=0 max-size-time=0 !
  jpegdec !
  videoconvert !
)

case "$MODE" in
  display)
    exec "$GST_LAUNCH" -v "${common[@]}" autovideosink sync=false
    ;;
  fps)
    exec "$GST_LAUNCH" -v "${common[@]}" \
      fpsdisplaysink video-sink=fakesink sync=false text-overlay=false
    ;;
  *)
    echo "Unknown mode: $MODE" >&2
    usage >&2
    exit 2
    ;;
esac
