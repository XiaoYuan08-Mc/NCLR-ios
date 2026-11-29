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

# 把 appiconset 里的某个尺寸复制成经典图标名（没有 Assets.car 时的退路）。
legacy_icon() {
    cp "$ICON_CATALOG/AppIcon.appiconset/$1" "$APP/$2"
}

test -f "$ICON_CATALOG/AppIcon.appiconset/Contents.json"
test -f "$ICON_CATALOG/AppIcon.appiconset/AppIcon1024x1024.png"

# Keep the independent in-app brand image. The per-size app icons now live
# only in AppIcon.appiconset, so nothing here can overwrite actool's output.
if [ -f "$ICON_DIR/BrandIcon.png" ]; then
    cp "$ICON_DIR/BrandIcon.png" "$APP/"
fi

# actool 在没有模拟器运行时的机器上会以非零状态退出，却又照常写出 PNG 和 partial
# plist。这里先收下状态码，再按实际产物决定走哪条路，避免 --set -e 提前中断。
ACTOOL_STATUS=0
xcrun --sdk iphoneos actool "$ICON_CATALOG" \
    --compile "$APP" \
    --platform iphoneos \
    --minimum-deployment-target 15.0 \
    --target-device iphone \
    --target-device ipad \
    --app-icon AppIcon \
    --output-partial-info-plist "$PARTIAL" \
    --output-format human-readable-text --warnings --errors || ACTOOL_STATUS=$?

if [ ! -s "$PARTIAL" ]; then
    echo "actool 没有产出 partial plist（状态码 $ACTOOL_STATUS）" >&2
    exit 1
fi

# actool 只有在机器上装了至少一个模拟器运行时时才会写 Assets.car；没有运行时的
# 机器（比如没下过 Simulator 的 Xcode）会照常产出 PNG 和 partial plist，却始终
# 不生成 car。这种情况下退回 CFBundleIconFiles 的经典图标集：iOS 15 以上照样认，
# 只是少了按需渲染的多层图标。有运行时的机器仍然强制要求 car。
HAS_CAR=0
if [ -s "$APP/Assets.car" ]; then
    HAS_CAR=1
else
    RUNTIME_COUNT="$(xcrun simctl list runtimes 2>/dev/null | grep -c '^iOS ' || true)"
    if [ "${RUNTIME_COUNT:-0}" -gt 0 ]; then
        echo "actool 没生成 Assets.car，但本机有模拟器运行时，按失败处理" >&2
        exit 1
    fi
    echo "warning: 本机没有模拟器运行时，改用 PNG 图标集" >&2
    # actool 顺手写出的两个 AppIcon*.png 只为 Assets.car 服务，回退时清掉。
    rm -f "$APP"/AppIcon*.png
    legacy_icon "AppIcon20x20@2x.png"      "Icon-20@2x.png"
    legacy_icon "AppIcon20x20@3x.png"      "Icon-20@3x.png"
    legacy_icon "AppIcon29x29~ipad.png"    "Icon-29.png"
    legacy_icon "AppIcon29x29@2x.png"      "Icon-29@2x.png"
    legacy_icon "AppIcon29x29@3x.png"      "Icon-29@3x.png"
    legacy_icon "AppIcon40x40~ipad.png"    "Icon-40.png"
    legacy_icon "AppIcon40x40@2x.png"      "Icon-40@2x.png"
    legacy_icon "AppIcon40x40@3x.png"      "Icon-40@3x.png"
    legacy_icon "AppIcon60x60@2x.png"      "Icon-60@2x.png"
    legacy_icon "AppIcon60x60@3x.png"      "Icon-60@3x.png"
    legacy_icon "AppIcon76x76~ipad.png"    "Icon-76.png"
    legacy_icon "AppIcon76x76@2x~ipad.png" "Icon-76@2x.png"
    legacy_icon "AppIcon83.5x83.5@2x~ipad.png" "Icon-83.5@2x.png"
fi

# Replace stale PNG icon declarations rather than merging arrays or
# dictionaries with conflicting names. Keep all non-icon app metadata.
python3 - "$APP/Info.plist" "$PARTIAL" "$HAS_CAR" <<'PY'
import plistlib
import sys
from pathlib import Path

info_path, partial_path = map(Path, sys.argv[1:3])
has_car = sys.argv[3] == "1"
info = plistlib.loads(info_path.read_bytes())
partial = plistlib.loads(partial_path.read_bytes())

# 经典图标集的名字，顺序照 iOS 的取值优先级排。
PHONE_ICONS = ["Icon-60@2x", "Icon-60@3x", "Icon-40", "Icon-40@2x", "Icon-40@3x",
               "Icon-29", "Icon-29@2x", "Icon-29@3x", "Icon-20", "Icon-20@2x", "Icon-20@3x"]
PAD_ICONS = ["Icon-83.5@2x", "Icon-76@2x", "Icon-76", "Icon-60@2x", "Icon-40@2x",
             "Icon-40", "Icon-29@2x", "Icon-29", "Icon-20@2x", "Icon-20"]

if has_car:
    primary = partial.get("CFBundleIcons", {}).get("CFBundlePrimaryIcon", {})
    if primary.get("CFBundleIconName", partial.get("CFBundleIconName")) != "AppIcon":
        raise SystemExit(f"actool did not register AppIcon as the primary icon: {partial}")
else:
    partial = {
        "CFBundleIcons": {"CFBundlePrimaryIcon": {"CFBundleIconFiles": PHONE_ICONS}},
        "CFBundleIcons~ipad": {"CFBundlePrimaryIcon": {"CFBundleIconFiles": PAD_ICONS}},
    }

for key in ("CFBundleIconFile", "CFBundleIconFiles", "CFBundleIconName",
            "CFBundleIcons", "CFBundleIcons~ipad"):
    info.pop(key, None)
info.update(partial)
info_path.write_bytes(plistlib.dumps(info, sort_keys=False))
PY
plutil -lint "$APP/Info.plist"
if [ "$HAS_CAR" = "1" ]; then
    echo "Compiled AppIcon asset catalog: $APP/Assets.car"
else
    echo "Compiled legacy PNG icons: $(ls "$APP"/Icon-*.png | wc -l | tr -d ' ') files"
fi

