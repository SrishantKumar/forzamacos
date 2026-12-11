#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

device="build/iphone-device"
sdk="$device/ios-libs"
mvk="build/ios-vulkan/MoltenVK/MoltenVK/dynamic/MoltenVK.xcframework/ios-arm64/MoltenVK.framework"
main="$device/ForzaHorizonMobile.app/ForzaHorizonMobile"

test -x "$main"
test -d "$mvk"

stage=$(mktemp -d "$PWD/build/iphone-stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT

app="$stage/Payload/ForzaHorizonMobile.app"
mkdir -p "$app/Frameworks" "$app/launcher" dist/ios

cp "$main" "$app/"
cp ios/Info.plist "$app/"
cp -R resources/launcher/* "$app/launcher/"
cp -R build/ios-sdk-source/docs/licenses "$app/licenses"
cp build/ios-sdk-source/LICENSE "$app/licenses/ReXGlue-LICENSE"

for spec in "120 AppIcon60@2x" "180 AppIcon60@3x" "152 AppIcon76@2x" "167 AppIcon83.5@2x"; do
  read -r size name <<< "$spec"
  sips -s format png -z "$size" "$size" resources/ForzaHorizon.icns --out "$app/$name.png" >/dev/null
done

cp -R "$mvk" "$app/Frameworks/"

for module in rexbase rexppc rexkernel rexxam rexxbdm rexapp rexfilesystem rexhid rexapu rexui rexgpu rexapu-sdl3 rexhid-sdl3 rexui-sdl3 rexgpu-xenos-vulkan SDL3.0; do
  lib="$app/Frameworks/lib$module.dylib"
  cp "$sdk/lib$module.dylib" "$lib"
done

cp "$device/libForzaHorizon_XMediaFacade_default.dylib" "$app/Frameworks/"
cp "$device/libForzaHorizon_SpeechFacade_default.dylib" "$app/Frameworks/"

for lib in "$app/Frameworks/"*.dylib; do
  while read -r path; do
    case "$path" in
      /*) install_name_tool -delete_rpath "$path" "$lib" ;;
    esac
  done < <(otool -l "$lib" | awk '/cmd LC_RPATH/{getline; getline; print $2}')
done

find "$app" -name .DS_Store -delete

for binary in "$app/ForzaHorizonMobile" "$app/Frameworks/"*.dylib "$app/Frameworks/MoltenVK.framework/MoltenVK"; do
  xcrun vtool -show-build "$binary" | grep -Eq 'platform IOS$'
  # An app-local C++ allocator is incompatible with strings resized by system libc++.
  if nm -gU "$binary" | awk '$NF == "__Znwm" || $NF == "__ZdlPv" {found=1} END {exit !found}'; then
    echo "Unexpected global C++ allocator in $binary" >&2
    exit 1
  fi
  while read -r dependency; do
    case "$dependency" in
      @rpath/*) test -f "$app/Frameworks/${dependency#@rpath/}" ;;
      /usr/lib/*|/System/Library/*) ;;
      *) echo "Unexpected dependency: $dependency" >&2; exit 1 ;;
    esac
  done < <(otool -L "$binary" | tail -n +2 | awk '{print $1}')
done

# Strip any existing linker ad-hoc signatures so sideloaders (AltStore/SideStore/Sideloadly) can re-sign cleanly.
for binary in "$app/ForzaHorizonMobile" "$app/Frameworks/"*.dylib "$app/Frameworks/MoltenVK.framework/MoltenVK"; do
  codesign --remove-signature "$binary" 2>/dev/null || true
done

target="dist/ios/ForzaHorizon-unsigned.ipa"
(cd "$stage" && COPYFILE_DISABLE=1 zip -q -1 -r ForzaHorizon-unsigned.ipa Payload)
unzip -tq "$stage/ForzaHorizon-unsigned.ipa"
mv "$stage/ForzaHorizon-unsigned.ipa" "$target"
ls -lh "$target"
