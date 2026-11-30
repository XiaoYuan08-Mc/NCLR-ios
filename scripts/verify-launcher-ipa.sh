#!/bin/bash
# Verify a launcher IPA, its source entry, and the features built into it.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IPA="${1:?usage: verify-launcher-ipa.sh path/to/app.ipa [source]}"
SOURCE="${2:-$ROOT/ios/main_l1.m}"

test -f "$IPA"
test -f "$SOURCE"
bash "$ROOT/scripts/check-launcher-source.sh" "$SOURCE"
source "$ROOT/scripts/ios-swift-support.sh"
nclr_configure_ios_toolchain
unzip -tq "$IPA"

UPLOAD="$(mktemp -d "${TMPDIR:-/tmp}/nclr-ipa-check.XXXXXX")"
trap 'rm -rf "$UPLOAD"' EXIT
unzip -q "$IPA" -d "$UPLOAD"

APP="$(find "$UPLOAD/Payload" -maxdepth 1 -name '*.app' -type d -print -quit)"
test -n "$APP"
EXECUTABLE="$APP/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Info.plist")"
test -f "$EXECUTABLE"
# lipo 要求先给输入文件再给操作，写成 `lipo -verify_arch arm64 file` 会把文件路径
# 当成架构名报错。
xcrun lipo "$EXECUTABLE" -verify_arch "$ARCH"
xcrun otool -l "$EXECUTABLE" > "$UPLOAD/load-commands.txt"
xcrun otool -L "$EXECUTABLE" > "$UPLOAD/libraries.txt"
xcrun nm -m -U "$EXECUTABLE" > "$UPLOAD/symbols.txt"
# 选择器名不进符号表，只存在 __objc_methname 里，nm 看不到，得扫字符串。
xcrun strings -a "$EXECUTABLE" > "$UPLOAD/strings.txt"

fail() {
    echo "$1" >&2
    exit 1
}

require_string() {
    grep -Fq "$1" "$UPLOAD/strings.txt" || fail "executable is missing the string: $1"
}

require_symbol() {
    grep -Fq "$1" "$UPLOAD/symbols.txt" || fail "executable is missing the symbol: $1"
}

require_library() {
    grep -Fq "$1" "$UPLOAD/libraries.txt" || fail "executable does not link: $1"
}

# 无 JIT 承诺：iOS 不允许第三方 App 申请可执行内存，二进制不该引用任何 JIT 辅助
# 符号。wasm 模组在 iOS 上走 wasmtime 的 pulley 解释器，不需要这些。
if grep -Eq '_pthread_jit_write_protect_np|_MAP_JIT' "$UPLOAD/symbols.txt"; then
    fail "executable references JIT helpers, which iOS cannot grant"
fi

python3 - "$APP/Info.plist" "$UPLOAD/load-commands.txt" "$SDK_NAME" <<'PY'
import plistlib
import re
import sys
from pathlib import Path

with Path(sys.argv[1]).open("rb") as handle:
    info = plistlib.load(handle)
commands = Path(sys.argv[2]).read_text()
sdk = sys.argv[3]
platform = "2" if sdk == "iphoneos" else "7"
bundle_platform = "iPhoneOS" if sdk == "iphoneos" else "iPhoneSimulator"
if not re.search(r"^\s*platform\s+" + platform + r"\s*$", commands, re.MULTILINE):
    raise SystemExit(f"executable does not target {sdk}")
if info.get("CFBundleSupportedPlatforms") != [bundle_platform]:
    raise SystemExit("bundle platform does not match the executable")
minimum = re.search(r"^\s*minos\s+(\S+)", commands, re.MULTILINE)

def version(value):
    parts = tuple(map(int, value.split(".")))
    return parts + (0,) * (3 - len(parts))

if minimum is None or version(minimum[1]) != version(info["MinimumOSVersion"]):
    raise SystemExit("bundle and executable minimum OS versions differ")
PY

# Check the feature methods and Swift bridge among defined symbols, including
# Swift classes whose private external symbols become local during linking.
require_string 'downloadConcurrencyChanged:'
require_symbol 'NCLRResourceDownloadConcurrency'

if nclr_uses_swift_sidebar "$SOURCE"; then
    require_symbol '_OBJC_CLASS_$_NCLRSidebarController'
    require_symbol 's11NCLRSidebar'
    require_library '/SwiftUI.framework/SwiftUI'
    grep -Fq 'path @executable_path/Frameworks ' "$UPLOAD/load-commands.txt" \
        || fail "executable has no @executable_path/Frameworks rpath"
    # 系统的 Swift 运行时用 /usr/lib/swift 绝对路径链接时，dyld 直接就能找到，不需要
    # 额外 rpath；只有二进制用 @rpath 引用运行时库，才必须补一条 rpath 或拷进包。
    if grep -Fq '@rpath/libswift' "$UPLOAD/libraries.txt"; then
        grep -Eq 'path (@executable_path/Frameworks|/usr/lib/swift) ' "$UPLOAD/load-commands.txt" \
            || fail "binary uses @rpath Swift libraries without a matching rpath"
    else
        require_library '/usr/lib/swift/libswiftCore.dylib'
    fi

    # The same scanner used during packaging identifies toolchain libraries
    # required in Frameworks, while system-provided Swift libraries stay in iOS.
    xcrun --sdk "$SDK_NAME" swift-stdlib-tool --print --platform "$SDK_NAME" \
        --scan-executable "$EXECUTABLE" --scan-folder "$APP/Frameworks" \
        > "$UPLOAD/swift-libraries.txt"
    while IFS= read -r library; do
        [ -n "$library" ] || continue
        [ -f "$APP/Frameworks/$(basename "$library")" ] \
            || fail "IPA is missing the Swift library: $library"
    done < "$UPLOAD/swift-libraries.txt"
    for library in "$APP/Frameworks/"*.dylib; do
        [ -f "$library" ] || continue
        xcrun lipo "$library" -verify_arch "$ARCH"
        codesign --verify --strict "$library"
    done
    printf 'SwiftUI sidebar and Swift runtime check passed\n'
fi

SHA256="$(shasum -a 256 "$IPA" | awk '{print $1}')"
printf 'ipa: %s\n' "$IPA"
printf 'source: %s\n' "$SOURCE"
printf 'sha256: %s\n' "$SHA256"
printf 'artifact check passed\n'
