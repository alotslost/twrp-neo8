#!/bin/bash
#
# 从固件分区镜像里提取 TWRP ramdisk 需要的私有文件。
#
#   sudo ./scripts/extract-blobs.sh <固件目录>              # 提取，并按 blobs/blobs.manifest 校验
#   sudo ./scripts/extract-blobs.sh <固件目录> --manifest   # 提取，并重新生成 blobs/blobs.manifest
#
# <固件目录> 里需要有 vendor.img 和 odm.img（EROFS 镜像，取自 OTA payload 或
# fastboot 备份）。脚本用 loop 挂载镜像，所以需要 root。
#
# 文件清单是 blobs/proprietary-files.txt，每行：
#   <分区>:<镜像内路径>   <device/realme/RE6402L1 下的目标路径>
# 源路径以 / 结尾表示整个目录。仓库里不附带这些文件，clone 之后要先跑一遍本脚本。
#
# 校验：每个文件都要在 blobs/blobs.manifest 里有相同的 sha256 和大小，
# 任何对不上的文件都会让脚本报错退出（--manifest 模式会改写清单）。
#
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEVICE_DIR="${REPO_DIR}/device/realme/RE6402L1"
LIST="${REPO_DIR}/blobs/proprietary-files.txt"
MANIFEST="${REPO_DIR}/blobs/blobs.manifest"
# 清单对应的固件版本，换固件时用环境变量覆盖后重新生成清单。
FIRMWARE_ID="${FIRMWARE_ID:-RMX8899_11.C.15_1150_202611051832}"

usage() {
    echo "用法: sudo $0 <固件目录> [--manifest]" >&2
    exit 1
}

[[ $# -ge 1 && $# -le 2 ]] || usage
[[ -d "$1" ]] || { echo "!! 固件目录不存在: $1" >&2; exit 1; }
FW_DIR="$(cd "$1" && pwd)"
MODE="verify"
[[ "${2:-}" == "--manifest" ]] && MODE="manifest"
[[ -z "${2:-}" || "$2" == "--manifest" ]] || usage
[[ "$(id -u)" -eq 0 ]] || { echo "!! 需要 root（loop 挂载）" >&2; exit 1; }
[[ -f "$LIST" ]] || { echo "!! 找不到 $LIST" >&2; exit 1; }
if [[ "$MODE" == "verify" && ! -f "$MANIFEST" ]]; then
    echo "!! 找不到 $MANIFEST，先用 --manifest 生成" >&2
    exit 1
fi

MNT="$(mktemp -d /tmp/extract-blobs.XXXXXX)"
MOUNTED=()
cleanup() {
    for m in "${MOUNTED[@]:-}"; do umount "$m" 2>/dev/null || true; done
    rmdir "$MNT" 2>/dev/null || true
}
trap cleanup EXIT

mount_partition() {
    local part="$1" img="${FW_DIR}/${1}.img" mnt="${MNT}/${1}"
    [[ -f "$img" ]] || { echo "!! 缺少镜像 $img" >&2; exit 1; }
    mkdir -p "$mnt"
    if ! mountpoint -q "$mnt"; then
        mount -t erofs -o loop,ro "$img" "$mnt" || { echo "!! 挂载失败: $img" >&2; exit 1; }
        MOUNTED+=("$mnt")
    fi
}

# ---- 读清单 ---------------------------------------------------------------
ENTRIES=()
while IFS= read -r line; do
    line="${line%%#*}"
    [[ -z "${line// /}" ]] && continue
    read -r src dst <<< "$line"
    [[ -n "$src" && -n "$dst" ]] || { echo "!! 清单格式错误: $line" >&2; exit 1; }
    ENTRIES+=("${src} ${dst}")
done < "$LIST"
[[ ${#ENTRIES[@]} -gt 0 ]] || { echo "!! $LIST 是空的" >&2; exit 1; }

declare -A PARTS=()
for e in "${ENTRIES[@]}"; do
    part="${e%%:*}"
    if [[ -z "${PARTS[$part]:-}" ]]; then
        mount_partition "$part"
        PARTS[$part]=1
    fi
done

# ---- 展开成文件 -----------------------------------------------------------
FILES=()
for e in "${ENTRIES[@]}"; do
    src="${e%% *}"; dst="${e##* }"
    part="${src%%:*}"; path="${src#*:}"
    mnt="${MNT}/${part}"
    if [[ "$path" == */ ]]; then
        [[ -d "${mnt}/${path}" ]] || { echo "!! 目录不存在: $src" >&2; exit 1; }
        while IFS= read -r f; do
            rel="${f#"${mnt}/${path}"}"
            FILES+=("${part}:${path}${rel} ${dst}${rel}")
        done < <(find "${mnt}/${path}" -type f | sort)
    else
        [[ -f "${mnt}/${path}" ]] || { echo "!! 文件不存在: $src" >&2; exit 1; }
        FILES+=("${src} ${dst}")
    fi
done

# ---- 校验 + 复制 ----------------------------------------------------------
NEW_MANIFEST="$(mktemp)"
fail=0
copied=0
for e in "${FILES[@]}"; do
    src="${e%% *}"; dst="${e##* }"
    part="${src%%:*}"; path="${src#*:}"
    f="${MNT}/${part}/${path}"
    sha="$(sha256sum "$f" | cut -d' ' -f1)"
    size="$(wc -c < "$f" | tr -d ' ')"
    printf '%s %s %s\n' "$sha" "$size" "$src" >> "$NEW_MANIFEST"

    if [[ "$MODE" == "verify" ]]; then
        want="$(awk -v s="$src" '$3 == s { print $1 " " $2 }' "$MANIFEST" | head -1)"
        if [[ -z "$want" ]]; then
            echo "!! 清单里没有 $src（换了固件？用 --manifest 重新生成）" >&2
            fail=1
            continue
        elif [[ "$want" != "${sha} ${size}" ]]; then
            echo "!! 校验失败 $src" >&2
            echo "     清单: $want" >&2
            echo "     实际: ${sha} ${size}" >&2
            fail=1
            continue
        fi
    fi

    target="${DEVICE_DIR}/${dst}"
    mkdir -p "$(dirname "$target")"
    cp -f "$f" "$target"
    case "$dst" in
        */bin/*) chmod 0755 "$target" ;;
        *)       chmod 0644 "$target" ;;
    esac
    copied=$((copied + 1))
    echo "   ${src}  ->  ${dst}"
done

if [[ "$MODE" == "manifest" ]]; then
    {
        echo "# blobs/blobs.manifest - sha256, size and source of every proprietary file"
        echo "# the TWRP ramdisk uses (see blobs/proprietary-files.txt)."
        echo "# firmware: ${FIRMWARE_ID}"
        echo "#"
        echo "# <sha256> <size> <partition>:<path>"
        sort -k3 "$NEW_MANIFEST"
    } > "$MANIFEST"
    echo "== 已重新生成 ${MANIFEST}（固件 ${FIRMWARE_ID}）"
fi
rm -f "$NEW_MANIFEST"

[[ $fail -eq 0 ]] || { echo "!! 有文件没通过校验，没有写入 ramdisk" >&2; exit 1; }
echo "== 已提取 ${copied} 个文件到 ${DEVICE_DIR}"
