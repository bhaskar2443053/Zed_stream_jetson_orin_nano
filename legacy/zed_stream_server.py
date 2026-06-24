#!/usr/bin/env python3
"""Serve a ZED stereo side-by-side MJPEG stream over HTTP."""

from __future__ import annotations

import argparse
import io
import logging
import signal
import socket
import sys
import threading
import time
from dataclasses import dataclass
from typing import Optional

try:
    import numpy as np
    from flask import Flask, Response, jsonify
    from PIL import Image
    import pyzed.sl as sl
except ImportError as exc:  # pragma: no cover - exercised on Jetson setup
    print(
        "Missing dependency. Install ZED SDK, then run "
        "./scripts/install_jetson_runtime.sh on the Jetson.\n"
        f"Import error: {exc}",
        file=sys.stderr,
    )
    raise


LOGGER = logging.getLogger("zed-stream")


RESOLUTIONS = {
    "AUTO": sl.RESOLUTION.AUTO,
    "HD2K": sl.RESOLUTION.HD2K,
    "HD1200": sl.RESOLUTION.HD1200,
    "HD1080": sl.RESOLUTION.HD1080,
    "HD720": sl.RESOLUTION.HD720,
    "SVGA": sl.RESOLUTION.SVGA,
    "VGA": sl.RESOLUTION.VGA,
}


@dataclass(frozen=True)
class StreamConfig:
    resolution: str
    fps: int
    jpeg_quality: int
    max_width: int


class ZedStereoStreamer:
    def __init__(self, config: StreamConfig) -> None:
        self.config = config
        self._camera = sl.Camera()
        self._runtime = sl.RuntimeParameters()
        self._left = sl.Mat()
        self._right = sl.Mat()
        self._condition = threading.Condition()
        self._thread: Optional[threading.Thread] = None
        self._stop = threading.Event()
        self._latest_jpeg: Optional[bytes] = None
        self._frame_id = 0
        self._last_frame_at = 0.0
        self._last_error = ""

    def open(self) -> None:
        init = sl.InitParameters()
        init.camera_resolution = RESOLUTIONS[self.config.resolution]
        init.camera_fps = self.config.fps
        init.depth_mode = sl.DEPTH_MODE.NONE
        init.sdk_verbose = 1

        status = self._camera.open(init)
        if status != sl.ERROR_CODE.SUCCESS:
            raise RuntimeError(f"Could not open ZED camera: {status}")

        info = self._camera.get_camera_information()
        LOGGER.info(
            "Opened ZED camera serial=%s model=%s firmware=%s sdk=%s",
            info.serial_number,
            info.camera_model,
            info.camera_configuration.firmware_version,
            sl.Camera.get_sdk_version(),
        )

    def start(self) -> None:
        self._thread = threading.Thread(target=self._capture_loop, name="zed-capture", daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()
        with self._condition:
            self._condition.notify_all()
        if self._thread:
            self._thread.join(timeout=5)
        self._camera.close()

    def wait_for_frame(self, last_seen: int, timeout: float = 5.0) -> tuple[int, Optional[bytes]]:
        with self._condition:
            self._condition.wait_for(
                lambda: self._frame_id != last_seen or self._stop.is_set(),
                timeout=timeout,
            )
            return self._frame_id, self._latest_jpeg

    def status(self) -> dict[str, object]:
        with self._condition:
            age = None if self._last_frame_at == 0 else round(time.time() - self._last_frame_at, 3)
            return {
                "ok": self._latest_jpeg is not None and not self._stop.is_set(),
                "frame_id": self._frame_id,
                "last_frame_age_seconds": age,
                "last_error": self._last_error,
                "resolution": self.config.resolution,
                "fps": self.config.fps,
                "jpeg_quality": self.config.jpeg_quality,
            }

    def _capture_loop(self) -> None:
        frame_period = 1.0 / max(self.config.fps, 1)
        while not self._stop.is_set():
            started = time.monotonic()
            try:
                status = self._camera.grab(self._runtime)
                if status == sl.ERROR_CODE.SUCCESS:
                    self._camera.retrieve_image(self._left, sl.VIEW.LEFT)
                    self._camera.retrieve_image(self._right, sl.VIEW.RIGHT)
                    stereo = np.concatenate((self._left.get_data(), self._right.get_data()), axis=1)
                    jpeg = self._encode_jpeg(stereo)
                    with self._condition:
                        self._latest_jpeg = jpeg
                        self._frame_id += 1
                        self._last_frame_at = time.time()
                        self._last_error = ""
                        self._condition.notify_all()
                else:
                    self._record_error(f"grab failed: {status}")
            except Exception as exc:  # pragma: no cover - defensive runtime path
                LOGGER.exception("Capture loop error")
                self._record_error(str(exc))

            elapsed = time.monotonic() - started
            if elapsed < frame_period:
                self._stop.wait(frame_period - elapsed)

    def _record_error(self, message: str) -> None:
        with self._condition:
            self._last_error = message
            self._condition.notify_all()
        time.sleep(0.1)

    def _encode_jpeg(self, bgra: np.ndarray) -> bytes:
        if bgra.ndim != 3 or bgra.shape[2] < 3:
            raise ValueError(f"unexpected image shape: {bgra.shape}")

        if bgra.shape[2] == 4:
            rgba = bgra[:, :, [2, 1, 0, 3]]
            image = Image.fromarray(rgba, "RGBA").convert("RGB")
        else:
            rgb = bgra[:, :, [2, 1, 0]]
            image = Image.fromarray(rgb, "RGB")

        if self.config.max_width > 0 and image.width > self.config.max_width:
            new_height = max(1, round(image.height * (self.config.max_width / image.width)))
            image = image.resize((self.config.max_width, new_height), Image.Resampling.BILINEAR)

        output = io.BytesIO()
        image.save(output, format="JPEG", quality=self.config.jpeg_quality)
        return output.getvalue()


def build_app(streamer: ZedStereoStreamer) -> Flask:
    app = Flask(__name__)

    @app.get("/")
    def index() -> str:
        return """<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>ZED Stereo Stream</title>
  <style>
    html, body { margin: 0; height: 100%; background: #111; color: #eee; font-family: sans-serif; }
    main { min-height: 100%; display: grid; grid-template-rows: auto 1fr; }
    header { padding: 10px 14px; background: #1d1d1d; display: flex; justify-content: space-between; gap: 16px; }
    img { width: 100%; height: 100%; object-fit: contain; background: #000; }
    a { color: #8fd3ff; }
  </style>
</head>
<body>
  <main>
    <header><strong>ZED stereo stream</strong><a href="/healthz">health</a></header>
    <img src="/stereo.mjpg" alt="ZED side-by-side stereo stream">
  </main>
</body>
</html>"""

    @app.get("/healthz")
    def healthz() -> Response:
        status = streamer.status()
        return jsonify(status), 200 if status["ok"] else 503

    @app.get("/snapshot.jpg")
    def snapshot() -> Response:
        _, jpeg = streamer.wait_for_frame(-1, timeout=2.0)
        if jpeg is None:
            return Response("No frame available\n", status=503, mimetype="text/plain")
        return Response(jpeg, mimetype="image/jpeg")

    @app.get("/stereo.mjpg")
    def stereo_mjpeg() -> Response:
        def generate():
            last_seen = -1
            while True:
                frame_id, jpeg = streamer.wait_for_frame(last_seen)
                if jpeg is None:
                    continue
                last_seen = frame_id
                yield (
                    b"--frame\r\n"
                    b"Content-Type: image/jpeg\r\n"
                    + f"Content-Length: {len(jpeg)}\r\n\r\n".encode("ascii")
                    + jpeg
                    + b"\r\n"
                )

        return Response(generate(), mimetype="multipart/x-mixed-replace; boundary=frame")

    return app


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default="0.0.0.0", help="HTTP bind address")
    parser.add_argument("--port", type=int, default=8080, help="HTTP port")
    parser.add_argument("--resolution", choices=sorted(RESOLUTIONS), default="HD720")
    parser.add_argument("--fps", type=int, default=10)
    parser.add_argument("--quality", type=int, default=75, help="JPEG quality, 1-95")
    parser.add_argument("--max-width", type=int, default=0, help="Resize side-by-side output to this width")
    return parser.parse_args()


def local_ip_hint() -> str:
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.connect(("8.8.8.8", 80))
            return sock.getsockname()[0]
    except OSError:
        return "127.0.0.1"


def main() -> int:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    args = parse_args()
    quality = min(95, max(1, args.quality))
    config = StreamConfig(
        resolution=args.resolution,
        fps=max(1, args.fps),
        jpeg_quality=quality,
        max_width=max(0, args.max_width),
    )
    streamer = ZedStereoStreamer(config)

    def shutdown(_signum, _frame) -> None:
        LOGGER.info("Stopping")
        streamer.stop()
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, shutdown)
    signal.signal(signal.SIGINT, shutdown)

    streamer.open()
    streamer.start()
    app = build_app(streamer)
    LOGGER.info("Open http://%s:%s/ from another device on the same network", local_ip_hint(), args.port)
    try:
        app.run(host=args.host, port=args.port, threaded=True)
    finally:
        streamer.stop()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

