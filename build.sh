#!/bin/zsh
set -eu
cd "$(dirname "$0")"

framework="${WEBRTC_FRAMEWORK_PATH:-.build/webrtc/LiveKitWebRTC.framework}"
[[ -d "$framework" ]] || python3 Tools/fetch_webrtc.py "$framework"

mkdir -p .build
stage=$(mktemp -d .build/pack.XXXXXX)
trap 'rm -rf "$stage"' EXIT
app="$stage/Payload/SkydiveiOS.app" inner="$stage/Payload/SkydiveiOS.app/Widgets.app" target=arm64-apple-ios16.0
mkdir -p "$app/Frameworks"
ditto "$framework" "$app/Frameworks/LiveKitWebRTC.framework"
rm -f "$app/Frameworks/LiveKitWebRTC.framework/.version"

Tools/bundle.sh "$app" iphoneos $target -O -import-objc-header Sources/Phone/PrivateAPI.h -F "${framework:h}" Sources/**/*.swift \
    -Xlinker -weak_framework -Xlinker IOKit -Xlinker -rpath -Xlinker @executable_path/Frameworks
Tools/widgets.sh "$inner" iphoneos $target Sources/Session/Service.swift
strip -x "$app/SkydiveiOS" "$inner/Starter" "$inner/PlugIns/Widgets.appex/SkydiveWidgets"
ldid -S "$app/Frameworks/LiveKitWebRTC.framework/LiveKitWebRTC"
ldid -SWidgets/Extension/entitlements.plist "$inner/PlugIns/Widgets.appex/SkydiveWidgets"
ldid -Sentitlements.plist "$inner/Starter" "$app/SkydiveiOS"

rm -f SkydiveiOS.tipa
(cd "$stage" && zip -qr "$OLDPWD/SkydiveiOS.tipa" Payload)
ls -lh SkydiveiOS.tipa
