#!/usr/bin/env python3
"""Receive a native ZED SDK stream and display it with OpenCV."""

from __future__ import annotations

import argparse
import socket
import sys

import cv2
import pyzed.sl as sl


def stream_endpoint(value: str) -> tuple[str, int]:
    try:
        host, port = value.rsplit(":", 1)
        port_int = int(port)
        socket.getaddrinfo(host, port_int)
        return host, port_int
    except (OSError, ValueError) as exc:
        raise argparse.ArgumentTypeError("expected HOST:PORT") from exc


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ip-address", required=True, type=stream_endpoint, help="Sender as HOST:PORT")
    parser.add_argument("--view", choices=["left", "right", "stereo"], default="stereo")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    host, port = args.ip_address

    init = sl.InitParameters()
    init.depth_mode = sl.DEPTH_MODE.NONE
    init.sdk_verbose = 1
    init.set_from_stream(host, port)

    camera = sl.Camera()
    status = camera.open(init)
    if status != sl.ERROR_CODE.SUCCESS:
        print(f"Stream open failed: {status}", file=sys.stderr)
        return 1

    runtime = sl.RuntimeParameters()
    left = sl.Mat()
    right = sl.Mat()
    window = f"ZED SDK stream {host}:{port}"

    try:
        while True:
            status = camera.grab(runtime)
            if status != sl.ERROR_CODE.SUCCESS:
                print(f"grab failed: {status}", file=sys.stderr)
                break

            if args.view == "left":
                camera.retrieve_image(left, sl.VIEW.LEFT)
                frame = left.get_data()
            elif args.view == "right":
                camera.retrieve_image(right, sl.VIEW.RIGHT)
                frame = right.get_data()
            else:
                camera.retrieve_image(left, sl.VIEW.LEFT)
                camera.retrieve_image(right, sl.VIEW.RIGHT)
                frame = cv2.hconcat([left.get_data(), right.get_data()])

            cv2.imshow(window, frame)
            if cv2.waitKey(1) & 0xFF in (ord("q"), 27):
                break
    finally:
        camera.close()
        cv2.destroyAllWindows()

    return 0


if __name__ == "__main__":
    raise SystemExit(main())

