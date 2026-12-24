#!/bin/zsh
# Runs the offline checks in an iPhone simulator. Pass a device name or UDID, or use whichever is already booted.
set -eu
cd "$(dirname "$0")/.."
device="${1:-booted}"
[[ "$device" == booted ]] || xcrun simctl bootstatus "$device" -b >/dev/null
out=$(mktemp -d /tmp/skydive-offline.XXXXXX)
trap 'rm -rf "$out"' EXIT
sources=(Sources/Support.swift Sources/Session/*.swift Sources/Voice/Speaker.swift Sources/Phone/{InkCanvas,Mark,Overlay,PhoneActions,ScreenCapture}.swift)
xcrun -sdk iphonesimulator swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-ios15.0-simulator" \
    -import-objc-header Sources/Phone/PrivateAPI.h $sources Tests/*.swift -lsqlite3 -o "$out/Offline"
xcrun simctl spawn "$device" "$out/Offline"
