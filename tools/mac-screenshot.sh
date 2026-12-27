#!/bin/zsh
# Opens the Mac app, takes a picture of each of its windows, and quits it. UI tests only drive the
# iPhone and iPad build, so this is how the Mac's screens are looked at.
#
#   tools/mac-screenshot.sh <app> <output folder> <seconds to wait> [arguments…]
#   tools/mac-screenshot.sh build/mac/Build/Products/Debug/ETHmetal.app shots 6 -demo YES -screen eth
#
# Give every argument a value (see App/Launch.swift). It pictures only that app's own windows. The
# terminal needs the Screen Recording permission.
set -eu
app=$1 folder=$2 seconds=$3
shift 3
mkdir -p "$folder"

"$app/Contents/MacOS/${app:t:r}" "$@" 2>/dev/null &
pid=$!
trap 'kill $pid 2>/dev/null || true' EXIT
sleep "$seconds"

windows=$(swift - "$pid" <<'SWIFT'
import CoreGraphics
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
for window in windows where "\(window["kCGWindowOwnerPID"]!)" == CommandLine.arguments[1] && "\(window["kCGWindowLayer"]!)" == "0" {
    print(window["kCGWindowNumber"]!)
}
SWIFT
)
index=1
for id in ${(f)windows}; do
  screencapture -x -o "-l$id" "$folder/window-$index.png"
  echo "$folder/window-$index.png"
  index=$((index + 1))
done
