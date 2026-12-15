#!/bin/bash
# 构建 Neo8（RMX8899 / RE6402L1）的 TWRP recovery.img。
#
#   ./scripts/build.sh              # 拷设备树 -> 打补丁 -> lunch -> make recoveryimage
#   ./scripts/build.sh -j 12        # 指定并行度
#   ./scripts/build.sh --no-patches # 只拷设备树，用上游源码构建
#   TWRP_SRC=/path/to/twrp ./scripts/build.sh
#
# 设备树以本仓库为准，每次构建都会 --delete 覆盖到 $TWRP_SRC/device/realme/RE6402L1，
# 因此不要在源码树里手改设备树。
set -euo pipefail

DEVICE=RE6402L1
TWRP_SRC=${TWRP_SRC:-/data/android/twrp}
REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
JOBS=$(nproc)
APPLY_PATCHES=1

while [ $# -gt 0 ]; do
    case "$1" in
        -j) JOBS=$2; shift 2 ;;
        --no-patches) APPLY_PATCHES=0; shift ;;
        -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 1 ;;
    esac
done

if [ ! -d "$TWRP_SRC/.repo" ]; then
    echo "TWRP_SRC=$TWRP_SRC 不是 repo 源码树" >&2
    exit 1
fi

# 私有 blob 不进仓库，构建前必须先从固件里提出来（blobs/proprietary-files.txt）。
check_blobs() {
    local list="$REPO_DIR/blobs/proprietary-files.txt" line src dst path missing=0
    [ -f "$list" ] || { echo "!! 找不到 $list" >&2; return 1; }
    while IFS= read -r line; do
        line="${line%%#*}"
        [ -z "${line// /}" ] && continue
        read -r src dst <<< "$line"
        path="$REPO_DIR/device/realme/$DEVICE/$dst"
        if [[ "$src" == */ ]]; then
            [ -d "$path" ] && [ -n "$(ls -A "$path" 2>/dev/null)" ] || { echo "   缺: $dst" >&2; missing=1; }
        else
            [ -f "$path" ] || { echo "   缺: $dst" >&2; missing=1; }
        fi
    done < "$list"
    return $missing
}

echo "==> 检查私有 blob"
if ! check_blobs; then
    echo "!! 设备树里缺少上面列出的私有 blob，先从固件提取：" >&2
    echo "   sudo ./scripts/extract-blobs.sh <固件目录>" >&2
    exit 1
fi

echo "==> 同步设备树到 $TWRP_SRC/device/realme/$DEVICE"
mkdir -p "$TWRP_SRC/device/realme"
rsync -a --delete "$REPO_DIR/device/realme/$DEVICE/" "$TWRP_SRC/device/realme/$DEVICE/"

# Soong discovers source files with git ls-files, so the synced device tree
# has to be a git repository for the Android.bp in it (cc_binary client for
# the wifi HAL) to be picked up. Commit whatever changed; this is idempotent.
if ! git -C "$TWRP_SRC/device/realme/$DEVICE" rev-parse --git-dir >/dev/null 2>&1; then
    git -C "$TWRP_SRC/device/realme/$DEVICE" init --quiet
fi
git -C "$TWRP_SRC/device/realme/$DEVICE" add -A
git -C "$TWRP_SRC/device/realme/$DEVICE" commit --quiet -m "sync from $(basename "$REPO_DIR")" 2>/dev/null || true

if [ "$APPLY_PATCHES" = 1 ]; then
    echo "==> 应用源码补丁"
    TWRP_SRC="$TWRP_SRC" "$REPO_DIR/scripts/apply-patches.sh"
fi

cd "$TWRP_SRC"
set +u
source build/envsetup.sh >/dev/null
lunch "twrp_${DEVICE}-bp2a-eng"
set -u

# Drop cached ramdisk/recovery outputs so changes under recovery/root always
# get repacked (make does not reliably notice files replaced inside the
# prebuilt ramdisk staging tree).
rm -f "$TWRP_SRC/out/target/product/$DEVICE/ramdisk-recovery.cpio" \
      "$TWRP_SRC/out/target/product/$DEVICE/ramdisk-recovery.img" \
      "$TWRP_SRC/out/target/product/$DEVICE/recovery.img"

echo "==> make recoveryimage -j$JOBS"
make recoveryimage -j"$JOBS"

IMG="$TWRP_SRC/out/target/product/$DEVICE/recovery.img"
STAMP=$(date +%Y%m%d-%H%M%S)
mkdir -p "$REPO_DIR/out"
cp "$IMG" "$REPO_DIR/out/recovery-$STAMP.img"
echo "==> $IMG"
echo "==> 已复制到 $REPO_DIR/out/recovery-$STAMP.img"
sha256sum "$REPO_DIR/out/recovery-$STAMP.img"
