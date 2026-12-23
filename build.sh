#!/bin/zsh
set -eu
cd "$(dirname "$0")"
mkdir -p .build

MIN_IOS="15.0"
fw_src="${WEBRTC_FRAMEWORK_PATH:-.build/webrtc/LiveKitWebRTC.framework}"
if [[ ! -d "$fw_src" ]]; then
    python3 Tools/fetch_webrtc.py "$fw_src"
fi

sdk=$(xcrun --sdk iphoneos --show-sdk-path)
stage=$(mktemp -d .build/pack.XXXXXX)
app="$stage/Payload/SkydiveiOS.app"
mkdir -p "$app/Frameworks"

cp Info.plist "$app/Info.plist"
ditto "$fw_src" "$app/Frameworks/LiveKitWebRTC.framework"
rm -rf "$app/Frameworks/LiveKitWebRTC.framework/Versions/A/_CodeSignature" "$app/Frameworks/LiveKitWebRTC.framework/.version"
ldid -S "$app/Frameworks/LiveKitWebRTC.framework/LiveKitWebRTC"

xcrun -sdk iphoneos clang -fobjc-arc -arch arm64 -isysroot "$sdk" -miphoneos-version-min="$MIN_IOS" -O2 \
    -c Sources/WebRTCShim.m -o "$stage/WebRTCShim.o"
xcrun -sdk iphoneos clang -fobjc-arc -arch arm64 -isysroot "$sdk" -miphoneos-version-min="$MIN_IOS" -O2 \
    -c Sources/DeviceSPI.m -o "$stage/DeviceSPI.o"

xcrun -sdk iphoneos swiftc -swift-version 5 -parse-as-library \
    -sdk "$sdk" -target "arm64-apple-ios$MIN_IOS" -O \
    -import-objc-header Sources/SkydiveiOS-Bridging-Header.h \
    Sources/*.swift "$stage/WebRTCShim.o" "$stage/DeviceSPI.o" \
    -lsqlite3 \
    -framework UIKit -framework SwiftUI -framework Foundation -framework Security \
    -framework AVFoundation -framework CoreVideo -framework CoreMedia \
    -framework CoreGraphics -framework Accelerate -framework QuartzCore \
    -framework IOSurface -framework UniformTypeIdentifiers \
    -Xlinker -rpath -Xlinker @executable_path/Frameworks \
    -Xlinker -dead_strip \
    -o "$app/SkydiveiOS"

strip -x "$app/SkydiveiOS"
ldid -Sentitlements.plist "$app/SkydiveiOS"

rm -f SkydiveiOS.tipa
(cd "$stage" && zip -qr "$OLDPWD/SkydiveiOS.tipa" Payload)
rm -rf "$stage"

ls -lh SkydiveiOS.tipa
echo "Built: $PWD/SkydiveiOS.tipa"
