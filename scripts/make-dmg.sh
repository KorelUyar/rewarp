#!/bin/zsh
# scripts/make-dmg.sh [app] [out.dmg]: Rewarp's install window (icon left, Applications right, designed background).
# Needs dmgbuild (pip install dmgbuild); DMGBUILD can point at it.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${1:-dist/Rewarp.app}"; OUT="${2:-dist/Rewarp.dmg}"
DMGBUILD="${DMGBUILD:-$(command -v dmgbuild || true)}"
[[ -n "$DMGBUILD" ]] || { echo "error: dmgbuild not found (pip install dmgbuild, or set DMGBUILD)" >&2; exit 1; }
[[ -f Resources/dmg/background.png ]] || { echo "error: Resources/dmg/background.png missing" >&2; exit 1; }
[[ ! -e "$OUT" ]] || mv "$OUT" "$OUT.old-$(date +%s)"          # never overwrite in place; old files are cleaned by hand
"$DMGBUILD" -s scripts/dmg-settings.py -D app="$APP" -D background="Resources/dmg/background.png" Rewarp "$OUT"
hdiutil verify "$OUT" >/dev/null
echo "Built $OUT ($(du -h "$OUT" | cut -f1))"
