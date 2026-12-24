#!/bin/zsh
# Runs the interface in an iPhone simulator against a made-up assistant. Pass a device name or UDID, or use whichever is already booted.
set -eu; setopt extendedglob
cd "$(dirname "$0")/.."
device="${1:-booted}"
[[ "$device" == booted ]] || xcrun simctl bootstatus "$device" -b >/dev/null
app=.build/preview/Skydive.app
mkdir -p "$app"
cp Info.plist Resources/AppIcon60x60@*.png "$app"
sources=(Sources/Support.swift Sources/App/*.swift~*/App.swift Sources/Session/*.swift~*/Service.swift Sources/Voice/{Ear,Loudness,Speaker}.swift Sources/Phone/{Fingertip,InkCanvas,Island,Mark,Overlay,PhoneActions,Pill}.swift)
xcrun -sdk iphonesimulator metal -target air64-apple-ios16.0-simulator Sources/App/Sky.metal -o "$app/default.metallib"
xcrun -sdk iphonesimulator swiftc -j "$(sysctl -n hw.ncpu)" -swift-version 5 -parse-as-library -target "$(uname -m)-apple-ios16.0-simulator" \
    -import-objc-header Sources/Phone/PrivateAPI.h $sources Tests/{Stubs,Preview}.swift -o "$app/SkydiveiOS"
xcrun simctl install "$device" "$app"
xcrun simctl launch --terminate-running-process "$device" io.github.tenoms.skydive-ios -speaksReplies NO
