#!/bin/zsh
# Runs the interface in an iPhone simulator against a made-up assistant. Pass a device name or UDID, or use whichever is already booted.
set -eu; setopt extendedglob
cd "$(dirname "$0")/.."
device="${1:-booted}"
[[ "$device" == booted ]] || xcrun simctl bootstatus "$device" -b >/dev/null
app=.build/preview/Skydive.app host=.build/preview/SkydiveWidgets.app target="$(uname -m)-apple-ios16.0-simulator"
Tools/widgets.sh $host iphonesimulator $target Tests/Service.swift
Tools/bundle.sh $app iphonesimulator $target -import-objc-header Sources/Phone/PrivateAPI.h \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __entitlements -Xlinker Widgets/Extension/entitlements.plist \
    Sources/Support.swift Sources/App/*.swift~*/App.swift Sources/Session/*.swift~*/(Service|Briefing).swift Sources/Voice/{Ear,Loudness,Speaker}.swift \
    Sources/Phone/{Destination,Fingertip,Gesture,InkCanvas,Island,Mark,Overlay,PhoneActions,Pill}.swift Tests/{Stubs,Service,Preview}.swift
for bundle in $host $app; do xcrun simctl install "$device" $bundle; done
xcrun simctl launch --terminate-running-process "$device" io.github.tenoms.skydive-ios -speaksReplies NO
