#!/bin/zsh
# Puts the app with the widgets together, for the phone or a simulator.
# widgets.sh <app> <sdk> <target> <service>
set -eu
app=$1 sdk=$2 target=$3 service=$4 appex="$1/PlugIns/Widgets.appex"
compile() { xcrun -sdk $sdk swiftc -O -wmo -swift-version 5 -parse-as-library -target $target -Xlinker -dead_strip "$@" }

mkdir -p "$appex"
cp Widgets/App/Info.plist Resources/AppIcon*x*.png "$app"
cp Widgets/Extension/{Info.plist,*.jpg} "$appex"
compile Widgets/App/Starter.swift Sources/Support.swift -o "$app/Starter"
compile -application-extension -Xlinker -e -Xlinker _NSExtensionMain -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __entitlements -Xlinker Widgets/Extension/entitlements.plist \
    Widgets/Extension/Widgets.swift Sources/Support.swift Sources/Session/Account.swift Sources/App/{AccountLabel,Daylight,Style}.swift $service -o "$appex/SkydiveWidgets"
