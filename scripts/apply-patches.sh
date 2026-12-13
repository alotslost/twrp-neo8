#!/bin/bash
# 把 patches/<project>/<nnnn-name>.patch 应用到 TWRP 源码树。
#
# patches/ 下的目录层级就是源码树里的项目路径，例如
#   patches/system/vold/0001-fbe2-decrypt.patch  ->  $TWRP_SRC/system/vold
#
# 已经打过的补丁会被跳过（用 --reverse --check 判断），
# 打不上会直接报错退出，通常意味着 TWRP 源码树不在上游状态
# （先在 $TWRP_SRC 里 repo forall -c 'git reset --hard'）。
set -euo pipefail

TWRP_SRC=${TWRP_SRC:-/data/android/twrp}
REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

if [ ! -d "$TWRP_SRC/.repo" ]; then
    echo "TWRP_SRC=$TWRP_SRC 不是 repo 源码树" >&2
    exit 1
fi

count=0
while IFS= read -r p; do
    rel=${p#"$REPO_DIR"/patches/}
    proj=${rel%/*}
    dir="$TWRP_SRC/$proj"
    if [ ! -d "$dir/.git" ] && ! git -C "$dir" rev-parse --git-dir >/dev/null 2>&1; then
        echo "缺少项目目录: $proj" >&2
        exit 1
    fi
    if git -C "$dir" apply --reverse --check "$p" >/dev/null 2>&1; then
        state="skip    "; note=" (已应用)"
    elif git -C "$dir" apply --check "$p" >/dev/null 2>&1; then
        git -C "$dir" apply "$p"
        state="apply   "; note=""
        count=$((count + 1))
    else
        echo "FAILED  $rel 无法应用，请先恢复 TWRP 源码树到上游状态" >&2
        exit 1
    fi
    echo "${state}${rel}${note}"
    # 打印每处改动的摘要：补丁主题 + 改到的文件。
    subject=$(sed -n 's/^Subject: \[PATCH[^]]*\] *//p' "$p" | head -1)
    [ -n "$subject" ] && echo "        摘要: $subject"
    grep '^+++ b/' "$p" | sed 's|^+++ b/|        改动: |'
done < <(find "$REPO_DIR/patches" -name '*.patch' | sort)

echo "本次应用 $count 个补丁"
