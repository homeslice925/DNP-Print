#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
app="$HOME/Library/Caches/local.fosenburg.dnpprint/DNP Print.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build/AppIcon.iconset
swift Tools/Icon.swift
iconutil -c icns .build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
cp Info.plist "$app/Contents/Info.plist"
source ./compile-color.sh
swiftc -O -target "$(uname -m)-apple-macos15.0" -import-objc-header Sources/CUPS.h Sources/*.swift "${color_objects[@]}" -lcups -o "$app/Contents/MacOS/DNPPrint"
cp "$lcms/LICENSE" "$app/Contents/Resources/LittleCMS-LICENSE.txt"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [[ "${1:-}" == install ]]; then
    mkdir -p "$HOME/Applications"
    ditto "$app" "$HOME/Applications/DNP Print.app"
    codesign --verify --strict "$HOME/Applications/DNP Print.app"
    if [[ -d "$PWD/Setup" ]]; then
        defaults write local.fosenburg.dnpprint setupFolder -string "$PWD/Setup"
    fi
fi
