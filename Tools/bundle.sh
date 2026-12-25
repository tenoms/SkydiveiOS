#!/bin/zsh
# Puts the app together for the phone or a simulator, with what Shortcuts has to know about it.
# bundle.sh <app> <sdk> <target> [arguments of swiftc for the app]
set -eu
app=$1 sdk=$2 target=$3; shift 3
work=$(mktemp -d /tmp/skydive-bundle.XXXXXX)
trap 'rm -rf "$work"' EXIT

mkdir -p "$app"
cp Info.plist Resources/AppIcon*x*.png "$app"
xcrun -sdk $sdk metal -target air64-${target#*-} Sources/App/Sky.metal -o "$app/default.metallib"

# Shortcuts reads about the actions in a file, made from what the compiler finds out about these types.
echo '["AppIntent", "AppEntity", "EntityQuery"]' > "$work/protocols"
xcrun -sdk $sdk swiftc -wmo -swift-version 5 -parse-as-library -target $target -Xlinker -dead_strip -module-name SkydiveiOS -emit-const-values-path "$work/values" -Xfrontend -const-gather-protocols-file -Xfrontend "$work/protocols" "$@" -o "$app/SkydiveiOS"
print -l ${(M)@:#*.swift} > "$work/sources"
echo "$work/values" > "$work/lists"
xcrun -sdk $sdk appintentsmetadataprocessor --output "$app" --module-name SkydiveiOS --target-triple $target --platform-family iOS --deployment-target 16.0 \
    --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" --sdk-root "$(xcrun -sdk $sdk --show-sdk-path)" --xcode-version "$(xcodebuild -version | sed -n 's/^Build version //p')" \
    --source-file-list "$work/sources" --swift-const-vals-list "$work/lists" --binary-file "$app/SkydiveiOS" --compile-time-extraction --force
