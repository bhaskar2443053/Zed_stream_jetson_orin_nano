# Streaming Fixes

This records the fixes applied after testing the cloned microSD card.

## Current Supported Stream

The supported sender is:

```text
scripts/start_zed_sdk_mjpeg_tcp_stream.sh
systemd/zed-mjpeg-tcp-stream.service
systemd/jetson-clocks.service
```

The supported receiver is:

```text
scripts/receive_zed_mjpeg_tcp_stream.sh
```

The stream is one merged `3840x1080@30` side-by-side MJPEG stream on TCP port
`5020`.

## Fixes Applied

### Old Service Grabbing The Camera

The cloned card still had the older UDP service available. If it starts first,
it can hold `/dev/video0` and prevent the ZED SDK pipeline from opening the
camera cleanly.

Fix:

```bash
sudo systemctl disable --now zed-udp-stream.service
```

The current installer also disables it automatically.

From the host, apply the current service files to a restored card with:

```bash
./scripts/deploy_mjpeg_tcp_stream_service.sh bhaskar@192.168.6.32
```

### 30 fps With Low Latency

The Jetson was already in 25W mode, but the clocks were still scaling. That can
hold the stream slightly below 30 fps and lets latency build up over time.

Fix:

```bash
sudo jetson_clocks
```

This is now persistent through:

```text
systemd/jetson-clocks.service
```

The MJPEG stream service has:

```text
After=network-online.target jetson-clocks.service
Wants=network-online.target jetson-clocks.service
```

So the clocks are locked before the stream starts.

### Receiver Pipeline Warning

`autovideosink` on the host does not support the `qos` property in the tested
GStreamer build.

Removed from the receiver:

```text
autovideosink qos=true
```

Kept:

```text
autovideosink sync=false
```

### Latency Accumulation

The sender and receiver both use one-frame leaky queues:

```text
queue leaky=downstream max-size-buffers=1 max-size-bytes=0 max-size-time=0
```

This prefers the newest frame over buffered old frames.

The TCP server keeps normal multipart recovery:

```text
recover-policy=none
```

`recover-policy=latest` was tested and rejected because it could break
multipart boundaries for new clients.

### Stereo Sync

Left and right images are kept inside one `3840x1080` JPEG frame. This avoids
separate network streams drifting out of sync.

### Exposure And Color Flicker

The stream locks camera controls:

```text
ctrl-aec-agc=false
ctrl-exposure=80
ctrl-gain=60
ctrl-whitebalance-auto=false
ctrl-whitebalance-temperature=4600
```

This prevents the left and right views from independently drifting in exposure
or white balance.

## Verify After Boot

On the Jetson:

```bash
nvpmodel -q
systemctl is-enabled jetson-clocks.service zed-mjpeg-tcp-stream.service
systemctl is-active jetson-clocks.service zed-mjpeg-tcp-stream.service
systemctl status zed-mjpeg-tcp-stream.service
```

Expected:

```text
NV Power Mode: 25W
enabled
enabled
active
active
```

On the receiver:

```bash
./scripts/receive_zed_mjpeg_tcp_stream.sh 192.168.6.32 5020 fps
```

Expected steady-state result:

```text
average: about 30 fps
dropped: 0
```
