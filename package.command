#!/bin/bash
# Create a local release candidate without replacing the development app.
set -euo pipefail
cd "$(dirname "$0")"
export LC_ALL=C
volume='Hanasou!'
mount="/Volumes/$volume"
app="$volume.app"
guide='Hanasou-Installation.pdf'
# Finder stores the backing image path in .DS_Store alongside the background alias.
# Keep the writable image outside the checkout and the account's home directory.
work=$(mktemp -d /private/tmp/hanasou.XXXXXXXX)
mounted=false
cleanup() {
  if $mounted; then
    hdiutil detach -quiet "$mount" || {
      echo "Eject $mount before removing $work" >&2
      return
    }
  fi
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
fail() { echo "Packaging failed: $*" >&2; exit 1; }
check_mount() {
  [[ ! -e "$mount" && ! -L "$mount" ]] || fail "Eject $mount first."
}
attach() {
  check_mount
  hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$mount" "$@"
  mounted=true
}
detach() {
  hdiutil detach -quiet "$mount"
  mounted=false
}
check_mount
./build.command --stage-only "$work/stage"
bundle="$work/stage/$app"
info="$bundle/Contents/Info.plist"
field() { plutil -extract "$1" raw -o - "$info"; }
version=$(field CFBundleShortVersionString)
build=$(field CFBundleVersion)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $build =~ ^[1-9][0-9]*$ ]] || fail 'Invalid version or build.'
if beta=$(field HanasouBetaNumber 2>/dev/null); then
  [[ $beta =~ ^[1-9][0-9]*$ ]] || fail 'Invalid beta number.'
  version="$version-beta.$beta"
fi
[[ $(field CFBundleIdentifier) == com.devaja.hanasou ]] || fail 'Unexpected bundle ID.'
binary="$bundle/Contents/MacOS/Hanasou"
arch=$(lipo -archs "$binary")
[[ $arch == arm64 ]] || fail "Unexpected architecture $arch"
minimum=$(vtool -show-build "$binary" | awk '$1 == "minos" {print $2}')
[[ $minimum == 14.0 ]] || fail "Review minimum macOS version: $minimum"
name="Hanasou-$version-$arch.dmg"
out="$work/output"
mkdir "$out"
cp -X "Distribution/$guide" "$out/$guide"
swift Distribution/Background.swift "$work"
tiffutil -cathidpicheck "$work/background-1.tiff" "$work/background-2.tiff" -out "$work/installer.tiff"

echo 'Arranging installer in Finder…'
hdiutil create -quiet -size 64m -fs HFS+ -volname "$volume" -nospotlight "$work/stage.dmg"
attach "$work/stage.dmg"
mkdir "$mount/.background"
cp -X "$work/installer.tiff" "$mount/.background/installer.tiff"
cp -RX "$bundle" "$mount/"
ln -s /Applications "$mount/Applications"
cp -X "$out/$guide" "$mount/Installation Guide.pdf"
osascript Distribution/Layout.applescript "$mount" configure
cp -X Resources/AppIcon.icns "$mount/.VolumeIcon.icns"
SetFile -a C "$mount"
# Let Finder finish writing the window state before unmounting.
sleep 2
[[ -s "$mount/.DS_Store" ]] || fail 'Finder did not save the layout.'
detach

echo 'Compressing and verifying the final disk image…'
hdiutil convert -quiet "$work/stage.dmg" -format UDZO -o "$out/$name"
codesign --sign - --identifier com.devaja.hanasou.dmg "$out/$name"
codesign --verify --strict "$out/$name"
hdiutil verify -quiet "$out/$name"
attach -readonly "$out/$name"
installed="$mount/$app"
codesign --verify --strict --deep "$installed"
codesign -dv "$installed" 2>&1 | grep -Fx 'Signature=adhoc' >/dev/null || fail 'Expected ad hoc signing.'
diff -qr "$bundle" "$installed"
swift Distribution/Audit.swift "$mount"
cmp "$out/$guide" "$mount/Installation Guide.pdf"
cmp Resources/AppIcon.icns "$mount/.VolumeIcon.icns"
cmp "$work/installer.tiff" "$mount/.background/installer.tiff"
grep -aqF installer.tiff "$mount/.DS_Store" || fail "Finder background reference missing."
[[ $(GetFileInfo -a "$mount") == *C* ]] || fail 'Missing custom volume icon flag.'
[[ $(readlink "$mount/Applications") == /Applications ]] || fail 'Invalid Applications shortcut.'
osascript Distribution/Layout.applescript "$mount" verify
"$installed/Contents/MacOS/Hanasou" --self-test > "$work/mounted.log"
detach
bash Tests/test-install.sh

(
  cd "$out"
  shasum -a 256 "$name" > "$name.sha256"
  shasum -a 256 -c "$name.sha256"
  cat > Release-Report.md <<REPORT
# Hanasou! $version · Build $build

Prepared locally by devaja on $(date -u '+%Y-%m-%d %H:%M UTC').

- Package **$name** ($(stat -f %z "$name") bytes)
- Bundle **com.devaja.hanasou**, $arch, macOS $minimum or later
- SHA-256 **$(awk '{print $1}' "$name.sha256")**
- App and disk image signed ad hoc. No Apple notarization.

## Passed

- Release build and self-tests before packaging and from the mounted image
- App and image signature verification, disk integrity and checksum verification
- Mounted app matched the staged bundle, including version and build
- Volume file inventory, licenses, resource contents and local account path checks
- Finder window size, item positions, background, volume icon, Applications link and bilingual PDF
- Separate disposable installer test covering a mounted DMG and temporary destination

## Still pending

Review Finder appearance, audit release contents and test a downloaded copy on a clean Mac before publishing.
REPORT
)
mkdir -p Release
target="Release/$version"
if [[ -e "$target" || -L "$target" ]]; then
  target="$target-build.$build-$(date -u +%Y%m%dT%H%M%SZ)"
fi
mkdir "$target"
mv "$out/"* "$target/"
echo "Created $target/$name"
