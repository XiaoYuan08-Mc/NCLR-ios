#!/bin/bash
# Compile the shared AppIcon asset catalog for iPhone and iPad. The catalog is
# generated from the same 512 px gold-apple artwork the Windows launcher uses,
# so both clients show the same icon instead of the old NCLR monogram.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$1"
OUT="$2"
ICON_DIR="$3"
ICON_CATALOG="$ROOT/ios/Assets.xcassets"
PARTIAL="$OUT/AppIcon-partial.plist"

test -f "$ICON_CATALOG/AppIcon.appiconset/Contents.json"
test -f "$ICON_CATALOG/AppIcon.appiconset/AppIcon1024x1024.png"

# Keep the independent in-app brand image. The per-size app icons now live
# only in AppIcon.appiconset, so nothing here can overwrite actool's output.
if [ -f "$ICON_DIR/BrandIcon.png" ]; then
    cp "$ICON_DIR/BrandIcon.png" "$APP/"
fi

xcrun --sdk iphoneos actool "$ICON_CATALOG" \
    --compile "$APP" \
    --platform iphoneos \
    --minimum-deployment-target 15.0 \
    --target-device iphone \
    --target-device ipad \
    --app-icon AppIcon \
    --output-partial-info-plist "$PARTIAL" \
    --output-format human-readable-text --warnings --errors

test -s "$APP/Assets.car"
test -s "$PARTIAL"

# Replace stale PNG icon declarations rather than merging arrays or
# dictionaries with conflicting names. Keep all non-icon app metadata.
python3 - "$APP/Info.plist" "$PARTIAL" <<'PY'
import plistlib
import sys
from pathlib import Path

info_path, partial_path = map(Path, sys.argv[1:])
info = plistlib.loads(info_path.read_bytes())
partial = plistlib.loads(partial_path.read_bytes())
primary = partial.get("CFBundleIcons", {}).get("CFBundlePrimaryIcon", {})
if primary.get("CFBundleIconName", partial.get("CFBundleIconName")) != "AppIcon":
    raise SystemExit(f"actool did not register AppIcon as the primary icon: {partial}")
for key in ("CFBundleIconFile", "CFBundleIconFiles", "CFBundleIconName",
            "CFBundleIcons", "CFBundleIcons~ipad"):
    info.pop(key, None)
info.update(partial)
info_path.write_bytes(plistlib.dumps(info, sort_keys=False))
PY
plutil -lint "$APP/Info.plist"
echo "Compiled AppIcon asset catalog: $APP/Assets.car"
