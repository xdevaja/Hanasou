#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
name='Hanasou!'
exe='Hanasou'
swift build -c release --product "$exe" -j 4
bin=$(swift build -c release --show-bin-path)
if [[ $# == 2 && $1 == --stage-only ]]; then
  stage=$2
  mkdir "$stage"
elif [[ $# == 0 ]]; then
  stage=$(mktemp -d "$PWD/.build/bundle.XXXXXXXX")
  cleanup_stage() {
    if [[ -d "$stage/previous.app" && ! -d "$name.app" ]]; then
      echo "Keeping $stage/previous.app because $name.app was not restored." >&2
      return
    fi
    rm -rf "$stage"
  }
  trap cleanup_stage EXIT
else
  echo "Usage: ./build.command [--stage-only NEW_DIRECTORY]" >&2
  exit 2
fi
contents="$stage/$name.app/Contents"
mkdir -p "$contents"/{Resources,MacOS}
cp Info.plist "$contents/"
cp -R Resources/en.lproj Resources/id.lproj "$contents/Resources/"
cp "$bin/$exe" "$contents/MacOS/"
# Remove local source paths from the staged copy before signing.
strip -S "$contents/MacOS/$exe"
cp Resources/AppIcon.icns Resources/speech-models.json "$contents/Resources/"
cp LICENSE "$contents/Resources/Hanasou-LICENSE.txt"
for f in LICENSE NOTICES; do
  cp "Vendor/WhisperKit/$f" "$contents/Resources/WhisperKit-$f.txt"
done
codesign --force --sign - "$stage/$name.app"
codesign --verify --strict --deep "$stage/$name.app"
"$contents/MacOS/$exe" --self-test
if [[ $# == 2 ]]; then exit 0; fi
if [[ -d "$name.app" ]]; then
  mv "$name.app" "$stage/previous.app"
fi
if ! mv "$stage/$name.app" "$name.app"; then
  if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$name.app"; fi
  exit 1
fi
if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$stage/previous-bundle"; fi
echo "Built $PWD/$name.app"
