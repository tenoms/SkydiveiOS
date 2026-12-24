#!/bin/zsh
# Runs the offline checks in an iPhone simulator. Pass a device name or UDID, or use whichever is already booted.
set -eu
cd "$(dirname "$0")/.."
device="${1:-booted}"
[[ "$device" == booted ]] || xcrun simctl bootstatus "$device" -b >/dev/null
out=$(mktemp -d /tmp/skydive-offline.XXXXXX)
trap 'rm -rf "$out"' EXIT
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
target="$(uname -m)-apple-ios15.0-simulator"
xcrun -sdk iphonesimulator clang -fobjc-arc -target "$target" -isysroot "$sdk" -c Tests/Stubs.m -o "$out/Stubs.o"
xcrun -sdk iphonesimulator swiftc -swift-version 5 -parse-as-library -sdk "$sdk" -target "$target" \
    -import-objc-header Tests/Stubs.h Tests/Offline.swift "$out/Stubs.o" \
    Sources/{Actions,Annotations,AuthStore,Core,HistoryStore,Overlay,Signaling,Speaker}.swift -lsqlite3 -o "$out/Offline"
xcrun simctl spawn "$device" "$out/Offline"
