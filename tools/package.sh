#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="build/m1/ForzaHorizon.app"
test -x "$app/Contents/MacOS/ForzaHorizon"
test -s "$app/Contents/Resources/ForzaHorizon.icns"
test -s "$app/Contents/Resources/launcher/index.html"
mkdir -p dist
target="${1:-dist/Forza Horizon Engine-macOS.dmg}"
if [[ -e "$target" || -L "$target" ]]; then
  rm -f "$target"
fi
stage=$(mktemp -d "${TMPDIR:-/tmp}/forza-engine-dmg.XXXXXX")
image_dir=$(mktemp -d "$PWD/dist/package.XXXXXX")
trap 'rm -rf "$stage" "$image_dir"' EXIT

ditto "$app" "$stage/Forza Horizon.app"
contents="$stage/Forza Horizon.app/Contents"
# Keep the SDK's Vulkan discovery path while storing its JSON under Resources.
if [[ -d "$contents/MacOS/vulkan" && ! -L "$contents/MacOS/vulkan" ]]; then
  mv "$contents/MacOS/vulkan" "$contents/Resources/vulkan"
  ln -s ../Resources/vulkan "$contents/MacOS/vulkan"
fi
rm -rf "$contents/Resources/game"
find "$stage/Forza Horizon.app" -name .DS_Store -delete
for lib in "$contents/MacOS/"*.dylib "$contents/Resources/vulkan/lib/"*.dylib; do
  codesign --force --sign - "$lib"
done
codesign --force --sign - "$stage/Forza Horizon.app"
codesign --verify --deep --strict "$stage/Forza Horizon.app"
ln -s /Applications "$stage/Applications"

image="$image_dir/Forza Horizon Engine.dmg"
hdiutil create -fs HFS+ -format ULFO -volname "Forza Horizon Engine" -srcfolder "$stage" "$image"
hdiutil verify "$image"
mv "$image" "$target"
ls -lh "$target"
