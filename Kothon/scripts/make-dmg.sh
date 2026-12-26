#!/bin/bash
# Builds a shareable, ad-hoc signed Kothon DMG from the last commit (HEAD).
# Usage: Kothon/scripts/make-dmg.sh      Output: Kothon/build/dist/Kothon-<version>.dmg
#
# It builds in a neutral folder, so the app matches the committed source and does not
# contain your home folder path. That folder is kept as a cache for the next run.
set -euo pipefail

ROOT="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
WORK="${KOTHON_RELEASE_DIR:-/private/tmp/kothon-release}"
OUT="$ROOT/Kothon/build/dist"
SRC="$WORK/src"
STAGE="$WORK/stage"

if ! git -C "$ROOT" diff --quiet HEAD; then
  echo "Note: uncommitted changes are not included in this build."
fi

rm -rf "$SRC" "$STAGE"
mkdir -p "$SRC" "$STAGE" "$OUT"
git -C "$ROOT" archive HEAD | tar -x -C "$SRC"

cd "$SRC/Kothon"
xcodegen generate --quiet
echo "Building (the first run takes several minutes)…"
if ! xcodebuild -project Kothon.xcodeproj -scheme Kothon -configuration Release \
  -derivedDataPath "$WORK/build" -skipMacroValidation -skipPackagePluginValidation \
  build > "$WORK/build.log" 2>&1; then
  grep -E 'error:' "$WORK/build.log" || tail -30 "$WORK/build.log"
  exit 1
fi

APP="$STAGE/Kothon.app"
ditto "$WORK/build/Build/Products/Release/Kothon.app" "$APP"

# Kothon's own license, plus those of the packages compiled into the app.
NOTICES="$APP/Contents/Resources/Licenses.txt"
{ echo "Kothon"; echo; cat "$SRC/LICENSE"; } > "$NOTICES"
for dir in "$WORK"/build/SourcePackages/checkouts/*/; do
  found=""
  while IFS= read -r file; do
    found=1
    printf '\n\n======== %s: %s ========\n\n' "$(basename "$dir")" "${file#"$dir"}" >> "$NOTICES"
    cat "$file" >> "$NOTICES"
  done < <(find "$dir" -type f \( -iname 'LICENSE*' -o -iname 'LICENCE*' -o -iname 'NOTICE*' -o -iname 'COPYING*' \) | sort)
  [ -n "$found" ] || echo "Warning: no license file found for $(basename "$dir")"
done

codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="$OUT/Kothon-$VERSION.dmg"
ln -s /Applications "$STAGE/Applications"
cp "$SRC/Kothon/scripts/first-open.txt" "$STAGE/Read me first.txt"
hdiutil create -quiet -ov -volname "Kothon $VERSION" -srcfolder "$STAGE" -format UDZO "$DMG"

(cd "$OUT" && shasum -a 256 "$(basename "$DMG")" | tee "$(basename "$DMG").sha256")
echo "Created $DMG"
