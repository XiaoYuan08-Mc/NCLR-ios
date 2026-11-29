#!/bin/bash
# Clone/pin upstream Horizon and overlay the iOS port crate, its four data
# crates, and the patch that adds them.
#
# Inputs:
#   HORIZON_DIR  upstream checkout (default: sibling ../horizon)
set -euxo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HORIZON_DIR="${HORIZON_DIR:-$ROOT/../horizon}"
PIN="69ab572dbd1bf2f2924a424f791014e09d9d0b50"

ARCHIVE_PARTS="$ROOT/vendor/horizon-69ab572.tar.gz"
if [ ! -d "$HORIZON_DIR/crates/horizon-core" ]; then
    rm -rf "$HORIZON_DIR"
    mkdir -p "$HORIZON_DIR"
    cat "$ARCHIVE_PARTS".?? | tar -xzf - -C "$HORIZON_DIR"
fi

# 解出来的树要当独立仓库用。放在本仓库内部（如 .local/horizon）时，如果直接跑
# git apply，git 会把它当成外层仓库的工作区，凡是命中外层 .gitignore（.local/、
# horizon-client/ 等）的路径都会被静默 "Skipped patch"，补丁一个也没打上，还能
# 拿到 0 退出码。先 git init 隔断，补丁才会真正落到文件里。
if [ ! -d "$HORIZON_DIR/.git" ]; then
    git init -q "$HORIZON_DIR"
fi

# The port crate plus the four crates it depends on.
rm -rf "$HORIZON_DIR/crates/horizon-ios"
cp -R "$ROOT/port/horizon-ios" "$HORIZON_DIR/crates/horizon-ios"

for crate in hzr-pack hzr-fetch hzr-device hzr-download hzr-bytecode hzr-export \
    hzr-export-behaviour hzr-export-blocks hzr-export-commands hzr-export-creative \
    hzr-export-entity hzr-export-gameplay hzr-export-items hzr-export-mob \
    hzr-export-models hzr-export-registries hzr-export-render hzr-export-shapes \
    hzr-export-structure hzr-export-world; do
    rm -rf "$HORIZON_DIR/crates/$crate"
    cp -R "$ROOT/port/$crate" "$HORIZON_DIR/crates/$crate"
done

# The patched winit carries the UIScene adoption and the late-start path that
# lets the launcher call UIApplicationMain first and start the engine on tap.
rm -rf "$HORIZON_DIR/third_party/winit"
cp -R "$ROOT/port/winit" "$HORIZON_DIR/third_party/winit"

python3 - "$HORIZON_DIR" <<'PY'
import sys
from pathlib import Path

root = Path(sys.argv[1])
members = ["horizon-ios", "hzr-pack", "hzr-fetch", "hzr-device", "hzr-download",
           "hzr-bytecode", "hzr-export", "hzr-export-behaviour", "hzr-export-blocks",
           "hzr-export-commands", "hzr-export-creative", "hzr-export-entity",
           "hzr-export-gameplay", "hzr-export-items", "hzr-export-mob",
           "hzr-export-models", "hzr-export-registries", "hzr-export-render",
           "hzr-export-shapes", "hzr-export-structure", "hzr-export-world"]

# Each crate ships with a standalone `[workspace]` so it can be tested on its
# own; inside Horizon it has to join the parent workspace instead.
for crate in members:
    manifest = root / "crates" / crate / "Cargo.toml"
    lines = manifest.read_text().splitlines()
    kept = [line for line in lines if line.strip() != "[workspace]"]
    manifest.write_text("\n".join(kept).rstrip() + "\n")

workspace = root / "Cargo.toml"
text = workspace.read_text()
for crate in members:
    marker = f'"crates/{crate}"'
    if marker not in text:
        text = text.replace("members = [", "members = [\n    " + marker + ",", 1)
if "[patch.crates-io]" not in text:
    text = text.rstrip() + '\n\n[patch.crates-io]\nwinit = { path = "third_party/winit" }\n'
elif 'winit = { path = "third_party/winit" }' not in text:
    text = text.replace(
        "[patch.crates-io]",
        '[patch.crates-io]\nwinit = { path = "third_party/winit" }',
        1,
    )
workspace.write_text(text)
PY

# 打补丁并且当场自证。git apply 对「被忽略的路径」只打印 "Skipped patch" 就返回
# 0，光看退出码会误判成功，所以打完必须能通过反向检查才算数。
apply_patch() {
    local name="$1"
    if (cd "$HORIZON_DIR" && git apply --check "$ROOT/patches/$name.patch"); then
        (cd "$HORIZON_DIR" && git apply "$ROOT/patches/$name.patch")
        if ! (cd "$HORIZON_DIR" && git apply --reverse --check "$ROOT/patches/$name.patch"); then
            echo "patch $name 没有真正写进 $HORIZON_DIR（检查忽略规则）" >&2
            exit 1
        fi
    elif (cd "$HORIZON_DIR" && git apply --reverse --check "$ROOT/patches/$name.patch"); then
        echo "$name already applied"
    else
        echo "patch $name does not apply to $PIN" >&2
        exit 1
    fi
}

apply_patch ios-all

# The mod API's touch hook, which the TouchController .hmod builds against: a
# hook declaration, its entry point and the call in the touch path. Applied on
# top of the iOS patch, so it has to come second. The quick-play patch opens
# `prepare_ios` to HORIZON_QUICK_PLAY so the launcher can join its server on tap.
apply_patch mod-api-touch-input
apply_patch ios-quick-play

echo "prepared $HORIZON_DIR at $PIN"
