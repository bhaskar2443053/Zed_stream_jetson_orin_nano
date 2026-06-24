# Legacy Streaming Attempts

These files are kept only as reference from earlier tests:

- UDP raw/JPEG/H.264 GStreamer streaming
- Python Flask MJPEG streaming
- Native ZED SDK H.264/H.265 streaming tests

They are not part of the current supported setup and should not be installed
for the working low-latency stream.

The current supported setup is documented in the project root `README.md` and
uses:

```text
scripts/start_zed_sdk_mjpeg_tcp_stream.sh
scripts/receive_zed_mjpeg_tcp_stream.sh
scripts/install_mjpeg_tcp_stream_service.sh
systemd/zed-mjpeg-tcp-stream.service
systemd/jetson-clocks.service
```
