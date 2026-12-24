#!/bin/zsh
set -eu
cd "$(dirname "$0")"

framework="${WEBRTC_FRAMEWORK_PATH:-.build/webrtc/LiveKitWebRTC.framework}"
[[ -d "$framework" ]] || python3 Tools/fetch_webrtc.py "$framework"

mkdir -p .build
stage=$(mktemp -d .build/pack.XXXXXX)
trap 'rm -rf "$stage"' EXIT
app="$stage/Payload/SkydiveiOS.app"
mkdir -p "$app/Frameworks"
cp Info.plist "$app"
for icon in Resources/AppIcon*.png; do
    [[ "${icon:t}" == "AppIcon1024.png" ]] && continue
    cp "$icon" "$app"
done
ditto "$framework" "$app/Frameworks/LiveKitWebRTC.framework"
rm -f "$app/Frameworks/LiveKitWebRTC.framework/.version"
ldid -S "$app/Frameworks/LiveKitWebRTC.framework/LiveKitWebRTC"

xcrun -sdk iphoneos swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-ios15.0 \
    -import-objc-header Sources/Phone/PrivateAPI.h -F "${framework:h}" Sources/**/*.swift \
    -lsqlite3 -Xlinker -weak_framework -Xlinker IOKit -Xlinker -rpath -Xlinker @executable_path/Frameworks -Xlinker -dead_strip -o "$app/SkydiveiOS"
strip -x "$app/SkydiveiOS"
ldid -Sentitlements.plist "$app/SkydiveiOS"

rm -f SkydiveiOS.tipa
(cd "$stage" && zip -qr "$OLDPWD/SkydiveiOS.tipa" Payload)
ls -lh SkydiveiOS.tipa
