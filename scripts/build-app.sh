#!/bin/zsh
# Builds dist/Rewarp.app (universal) and dist/Rewarp.zip.
#   REWARP_ARCHS=arm64          a quick build for this Mac only
#   REWARP_VERSION=0.1.7        the version written into the app
#   REWARP_SIGN=<program>       signs a path: <program> <path> [--identifier <id>]. Default: scripts/sign.local when
#                               it is there (gitignored, the maintainer's), otherwise an ad-hoc signature (your Mac only).
#   REWARP_UPDATE_REPO=<o/r>    turns the updater on and points it at that GitHub repository's releases. Default: off.
# Toolchain: Command Line Tools with the macOS 26.5 SDK, native build system.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${REWARP_VERSION:-0.1.7}"
BUILD="$(date +%Y%m%d%H%M)"
export DEVELOPER_DIR=/Library/Developer/CommandLineTools SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
./scripts/build-vendor.sh
ARCHS=(${=REWARP_ARCHS:-arm64 x86_64})
BINS=()
for arch in $ARCHS; do
  o=(--build-system native -c release --scratch-path ".build/$arch" --triple "$arch-apple-macosx14.0")
  [ "${REWARP_DEV:-}" = 1 ] && o+=(-Xswiftc -DREWARP_DEV)      # recording hooks; never in a build that leaves this Mac
  swift build $o --product Rewarp
  BINS+=("$(swift build $o --show-bin-path)/Rewarp")
done
APP=dist/Rewarp.app
rm -rf dist && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
mkdir -p "$APP/Contents/Helpers"
cp Vendor/lame/lame "$APP/Contents/Helpers/lame"
mkdir -p "$APP/Contents/Resources/Fonts"; cp Vendor/fonts/*.ttf "$APP/Contents/Resources/Fonts/"
{ cat Resources/Licenses.txt; printf '\n\n===== LAME =====\n\n'; cat Vendor/lame/LICENSE; printf '\n\n===== libwebp =====\n\n'; cat Vendor/webp/LICENSE; printf '\n\n===== Carlito =====\n\n'; cat Vendor/fonts/carlito-OFL.txt; printf '\n\n===== Caladea =====\n\n'; cat Vendor/fonts/caladea-OFL.txt } > "$APP/Contents/Resources/Licenses.txt"
lipo -create $BINS -output "$APP/Contents/MacOS/Rewarp"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"
UPDATE_REPO="${REWARP_UPDATE_REPO:-}"
[[ -z "$UPDATE_REPO" || "$UPDATE_REPO" =~ '^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$' ]] || { echo "error: REWARP_UPDATE_REPO must be owner/repo" >&2; exit 1; }
plutil -replace RewarpUpdateRepo -string "$UPDATE_REPO" "$APP/Contents/Info.plist"
# AppIcon.icns for every macOS, Assets.car (compiled from AppIcon.icon) for the light and dark look of macOS 26.
cp Resources/AppIcon/AppIcon.icns Resources/AppIcon/Assets.car Resources/menubar-mark*.png Resources/holiday.heic Resources/ribbon-welcome.mov "$APP/Contents/Resources/"
cp -R Resources/en.lproj Resources/de.lproj "$APP/Contents/Resources/"
plutil -lint "$APP/Contents/Info.plist" "$APP"/Contents/Resources/*.lproj/*.strings >/dev/null
STAMP="$(otool -l "$APP/Contents/MacOS/Rewarp" | awk '/LC_BUILD_VERSION/{f=1} f && $1=="sdk"{print $2; exit}')"
[[ "$STAMP" != 14.* ]] || { echo "error: stamped with SDK $STAMP" >&2; exit 1; }
sign() {   # path [--identifier id]
  if [[ -n "${REWARP_SIGN:-}" ]]; then "$REWARP_SIGN" "$@"
  elif [[ -x scripts/sign.local ]]; then scripts/sign.local "$@"
  else local p=$1; local -a id=(); [[ "${2:-}" == --identifier ]] && id=(--identifier "$3")
    codesign --force --options runtime --timestamp=none -s - $id "$p"; fi
}
[[ -n "${REWARP_SIGN:-}" || -x scripts/sign.local ]] || echo "note: no signing tool, signing ad hoc (runs on this Mac only)" >&2
sign "$APP/Contents/Helpers/lame" --identifier com.koreluyar.rewarp.lame
sign "$APP"
ditto -c -k --keepParent "$APP" dist/Rewarp.zip
echo "Built $APP $VERSION ($BUILD)${REWARP_DEV:+ DEV BUILD with recording hooks, not for anyone else}"
