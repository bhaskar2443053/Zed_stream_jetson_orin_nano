#!/usr/bin/env python3
"""Stream a ZED camera with the native ZED SDK streaming module."""

from __future__ import annotations

import argparse
import signal
import sys
import time

import pyzed.sl as sl


RESOLUTIONS = {
    "AUTO": sl.RESOLUTION.AUTO,
    "HD2K": sl.RESOLUTION.HD2K,
    "HD1200": sl.RESOLUTION.HD1200,
    "HD1080": sl.RESOLUTION.HD1080,
    "HD720": sl.RESOLUTION.HD720,
    "SVGA": sl.RESOLUTION.SVGA,
    "VGA": sl.RESOLUTION.VGA,
}

CODECS = {
    "H264": sl.STREAMING_CODEC.H264,
    "H265": sl.STREAMING_CODEC.H265,
}


def set_if_supported(obj: object, name: str, value: object) -> None:
    try:
        setattr(obj, name, value)
    except AttributeError:
        pass


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--resolution", choices=sorted(RESOLUTIONS), default="HD720")
    parser.add_argument("--fps", type=int, default=30)
    parser.add_argument("--port", type=int, default=30000)
    parser.add_argument("--bitrate", type=int, default=8000, help="Streaming bitrate in kbit/s")
    parser.add_argument("--codec", choices=sorted(CODECS), default="H264")
    parser.add_argument("--gop-size", type=int, default=5)
    return parser.parse_args()


def main() -> int:
    args = parse_args()

    init = sl.InitParameters()
    init.camera_resolution = RESOLUTIONS[args.resolution]
    init.camera_fps = args.fps
    init.depth_mode = sl.DEPTH_MODE.NONE
    init.sdk_verbose = 1

    camera = sl.Camera()
    status = camera.open(init)
    if status != sl.ERROR_CODE.SUCCESS:
        print(f"Camera open failed: {status}", file=sys.stderr)
        return 1

    stream_params = sl.StreamingParameters()
    stream_params.port = args.port
    stream_params.codec = CODECS[args.codec]
    stream_params.bitrate = args.bitrate
    set_if_supported(stream_params, "gop_size", args.gop_size)
    set_if_supported(stream_params, "adaptative_bitrate", False)
    set_if_supported(stream_params, "target_framerate", args.fps)

    status = camera.enable_streaming(stream_params)
    if status != sl.ERROR_CODE.SUCCESS:
        print(f"Streaming start failed: {status}", file=sys.stderr)
        camera.close()
        return 1

    running = True

    def stop(_signum, _frame) -> None:
        nonlocal running
        running = False

    signal.signal(signal.SIGINT, stop)
    signal.signal(signal.SIGTERM, stop)

    runtime = sl.RuntimeParameters()
    print(f"Streaming ZED SDK {args.codec} on UDP port {args.port}")
    print("Receiver example: python zed_sdk_stream_receiver.py --ip-address <jetson-ip>:{}".format(args.port))

    try:
        while running:
            status = camera.grab(runtime)
            if status != sl.ERROR_CODE.SUCCESS:
                print(f"grab failed: {status}", file=sys.stderr)
                time.sleep(0.05)
            else:
                time.sleep(0.001)
    finally:
        camera.disable_streaming()
        camera.close()

    return 0


if __name__ == "__main__":
    raise SystemExit(main())

