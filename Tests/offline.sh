#!/bin/zsh
# Runs the offline checks in an iPhone simulator. Pass a device name or UDID, or use whichever is already booted.
set -eu
cd "$(dirname "$0")/.."
device="${1:-booted}"
[[ "$device" == booted ]] || xcrun simctl bootstatus "$device" -b >/dev/null
out=$(mktemp -d /tmp/skydive-offline.XXXXXX)
trap 'rm -rf "$out"' EXIT
sources=(Sources/Support.swift Sources/Session/*.swift Sources/App/Shelf.swift Sources/Voice/{Ear,Loudness,Speaker}.swift Sources/Phone/{Destination,Fingertip,Gesture,InkCanvas,Island,Mark,Overlay,PhoneActions,Pill,ScreenCapture}.swift)
xcrun -sdk iphonesimulator swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-ios16.0-simulator" \
    -import-objc-header Sources/Phone/PrivateAPI.h $sources Tests/{Stubs,Offline}.swift -o "$out/Offline"
xcrun simctl spawn "$device" "$out/Offline"
