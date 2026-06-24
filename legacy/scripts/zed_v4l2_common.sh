#!/usr/bin/env bash

find_zed_video_device() {
  if [[ -n "${ZED_DEVICE:-}" ]]; then
    readlink -f "$ZED_DEVICE"
    return
  fi

  local path device info
  for path in /dev/v4l/by-id/*ZED* /dev/v4l/by-id/*zed* /dev/v4l/by-id/*Stereolabs* /dev/v4l/by-id/*stereolabs*; do
    [[ -e "$path" ]] || continue
    readlink -f "$path"
    return
  done

  for device in /dev/video*; do
    [[ -e "$device" ]] || continue
    info="$(v4l2-ctl -d "$device" --all 2>/dev/null || true)"
    if grep -Eiq 'zed|stereo|stereolabs' <<<"$info"; then
      echo "$device"
      return
    fi
  done

  echo "/dev/video0"
}

