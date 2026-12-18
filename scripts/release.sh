#!/bin/zsh
# scripts/release.sh <version> [--publish]
# Builds the release app (updater on, pointed at this repository), checks it, and with --publish puts it on GitHub
# as release v<version> with Rewarp.dmg (the install window people download) and Rewarp.zip (the one name the
# updater looks for). Without --publish it only builds and checks, so a dry run changes nothing online.
# Needs dmgbuild for the DMG (pip install dmgbuild; DMGBUILD can point at it).
#   REWARP_REPO   owner/repo of the releases (default KorelUyar/rewarp)
#   NOTES         a file with the release notes (default: a short line)
set -euo pipefail
cd "$(dirname "$0")/.."
V="${1:?usage: scripts/release.sh <version> [--publish]}"; PUBLISH="${2:-}"
REPO="${REWARP_REPO:-KorelUyar/rewarp}"
[[ "$V" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || { echo "error: version must look like 0.2.0" >&2; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "error: commit or stash your changes first" >&2; exit 1; }
if [[ "$PUBLISH" == --publish ]]; then
  gh release view "v$V" --repo "$REPO" >/dev/null 2>&1 && { echo "error: v$V exists already" >&2; exit 1; }
fi

REWARP_VERSION="$V" REWARP_UPDATE_REPO="$REPO" ./scripts/build-app.sh
APP=dist/Rewarp.app ZIP=dist/Rewarp.zip DMG=dist/Rewarp.dmg
fail() { echo "error: $*" >&2; exit 1; }
codesign --verify --deep --strict "$APP" || fail "signature"
[[ "$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")" == "$V" ]] || fail "version"
[[ "$(plutil -extract RewarpUpdateRepo raw "$APP/Contents/Info.plist")" == "$REPO" ]] || fail "update repository"
# Recording hooks exist only in REWARP_DEV builds; a release must not carry them.
# Captured before matching: with pipefail, `strings … | grep -q` reports a match as a failure (SIGPIPE) and lets it through.
[[ "$(strings "$APP/Contents/MacOS/Rewarp")" != *REWARP_DEMO_AUTOPLAY* ]] || fail "a dev build (REWARP_DEV) can't be released"
[[ "$(codesign -dv "$APP" 2>&1)" != *Signature=adhoc* ]] || fail "ad-hoc signed: the updater of installed copies would refuse it"
[[ "$(lipo -archs "$APP/Contents/MacOS/Rewarp")" == *arm64*x86_64* || "$(lipo -archs "$APP/Contents/MacOS/Rewarp")" == *x86_64*arm64* ]] || fail "not universal"
./scripts/make-dmg.sh "$APP" "$DMG"
# The app inside the DMG must be the checked one, still validly signed.
MNT="$(mktemp -d)"; hdiutil attach -nobrowse -readonly -mountpoint "$MNT" "$DMG" >/dev/null
if codesign --verify --deep --strict "$MNT/Rewarp.app" && [[ -L "$MNT/Applications" ]]; then OK=0; else OK=1; fi
hdiutil detach "$MNT" >/dev/null; (( OK == 0 )) || fail "the app in the DMG"
SUM="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"; DSUM="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
echo "Checked: Rewarp $V, zip $(du -h "$ZIP" | cut -f1) sha256 $SUM, dmg $(du -h "$DMG" | cut -f1) sha256 $DSUM"

[[ "$PUBLISH" == --publish ]] || { echo "Dry run: nothing published. Add --publish to release v$V on $REPO."; exit 0; }
git tag -a "v$V" -m "Rewarp $V" && git push origin "v$V"
NOTES_FILE="${NOTES:-}"
if [[ -z "$NOTES_FILE" ]]; then NOTES_FILE="$(mktemp)"; printf 'Rewarp %s\n\nSHA-256 of Rewarp.dmg: `%s`\nSHA-256 of Rewarp.zip: `%s`\n' "$V" "$DSUM" "$SUM" > "$NOTES_FILE"; fi
gh release create "v$V" "$DMG" "$ZIP" --repo "$REPO" --title "Rewarp $V" --notes-file "$NOTES_FILE" --verify-tag
# What the updater will read, checked from outside.
URL="$(gh api "repos/$REPO/releases/latest" --jq '.assets[] | select(.name=="Rewarp.zip") | .browser_download_url')"
[[ "$URL" == "https://github.com/$REPO/releases/download/v$V/Rewarp.zip" ]] || fail "latest release asset is $URL"
echo "Released v$V: $URL"
