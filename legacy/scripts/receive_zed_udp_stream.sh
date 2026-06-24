#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  receive_zed_udp_stream.sh [PORT] [MODE]

Modes:
  rtpjpeg      GStreamer RTP/JPEG receiver. Default.
  rtph264      GStreamer RTP/H.264 receiver.
  mpegts-h264  ffplay UDP MPEG-TS receiver.
  raw          GStreamer RTP raw YUY2 receiver.

Environment for raw mode:
  ZED_WIDTH=2560
  ZED_HEIGHT=720
EOF
}

if [[ $# -gt 2 ]]; then
  usage >&2
  exit 2
fi

PORT="${1:-5000}"
MODE="${2:-rtpjpeg}"
WIDTH="${ZED_WIDTH:-2560}"
HEIGHT="${ZED_HEIGHT:-720}"

udp_src=(udpsrc port="$PORT")
if [[ -n "${MULTICAST_GROUP:-}" ]]; then
  udp_src=(udpsrc multicast-group="$MULTICAST_GROUP" auto-multicast=true port="$PORT")
fi

case "$MODE" in
  rtpjpeg)
    exec gst-launch-1.0 -v \
      "${udp_src[@]}" caps="application/x-rtp,media=(string)video,clock-rate=(int)90000,encoding-name=(string)JPEG,payload=(int)26" ! \
      rtpjitterbuffer latency=0 drop-on-latency=true ! \
      rtpjpegdepay ! jpegdec ! videoconvert ! \
      autovideosink sync=false
    ;;
  rtph264)
    exec gst-launch-1.0 -v \
      "${udp_src[@]}" caps="application/x-rtp,media=(string)video,clock-rate=(int)90000,encoding-name=(string)H264,payload=(int)96" ! \
      rtpjitterbuffer latency=0 drop-on-latency=true ! \
      rtph264depay ! h264parse ! avdec_h264 ! videoconvert ! \
      autovideosink sync=false
    ;;
  mpegts-h264)
    exec ffplay \
      -fflags nobuffer \
      -flags low_delay \
      -framedrop \
      -probesize 32 \
      -analyzeduration 0 \
      "udp://@:${PORT}?fifo_size=1000000&overrun_nonfatal=1"
    ;;
  raw)
    exec gst-launch-1.0 -v \
      "${udp_src[@]}" caps="application/x-rtp,media=(string)video,clock-rate=(int)90000,encoding-name=(string)RAW,payload=(int)96,sampling=(string)YCbCr-4:2:2,depth=(string)8,width=(string)${WIDTH},height=(string)${HEIGHT}" ! \
      rtpjitterbuffer latency=0 drop-on-latency=true ! \
      rtpvrawdepay ! videoconvert ! \
      autovideosink sync=false
    ;;
  *)
    echo "Unknown mode: $MODE" >&2
    usage >&2
    exit 2
    ;;
esac
