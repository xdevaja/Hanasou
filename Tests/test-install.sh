#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
root=$(mktemp -d "$PWD/.build/install-check.XXXXXXXX")
mount="$root/mounted"
cleanup() {
  if [[ -d "$mount" ]]; then
    hdiutil detach "$mount" -quiet || return
  fi
  rm -rf "$root"
}
trap cleanup EXIT
contents="$root/source/Hanasou!.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cp Info.plist "$contents/"
plutil -replace CFBundleIdentifier -string "com.devaja.hanasou.fixture.$(uuidgen)" "$contents/Info.plist"
cp -R Resources/{en,id}.lproj Resources/AppIcon.icns "$contents/Resources/"
swiftc Sources/Hanasou/{DiskImageInstall,InterfaceLanguage}.swift Tests/InstallCheck.swift -o "$contents/MacOS/Hanasou"
codesign -s - "$root/source/Hanasou!.app"
hdiutil create -quiet -format UDZO -fs HFS+ -srcfolder "$root/source" "$root/test.dmg"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mount" "$root/test.dmg"
"$mount/Hanasou!.app/Contents/MacOS/Hanasou" "$root"
codesign --verify --strict --deep "$root/Applications/Hanasou!.app"
