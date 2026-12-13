#!/bin/bash
#
# 检查 TWRP 源码树里被补丁碰过的项目：除了 patches/ 里的补丁，工作区不能有别的改动。
#
#   ./scripts/verify-upstream-pristine.sh          # 全部 pristine 才返回 0
#
# 判定（对 patches/ 下的每个项目）：
#   pristine  工作区 == 上游 HEAD，并且补丁能干净应用   -> 还没打过
#   patched   工作区 == 上游 HEAD + 该项目的全部补丁    -> 已经打过
#   dirty     工作区里有补丁之外的改动                 -> 源码树被手改过
#   conflict  补丁和上游 HEAD 对不上
#
# 做法：git worktree 拉一份 HEAD 出来，把补丁打上去，再和工作区逐文件比较。
# 改完上游要同步更新 patches/，否则这里会报 dirty。
set -euo pipefail

TWRP_SRC=${TWRP_SRC:-/data/android/twrp}
REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

if [ ! -d "$TWRP_SRC/.repo" ]; then
    echo "TWRP_SRC=$TWRP_SRC 不是 repo 源码树" >&2
    exit 1
fi

pristine=0
patched=0
dirty=0
conflict=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

while IFS= read -r proj; do
    dir="$TWRP_SRC/$proj"
    if [ ! -d "$dir" ]; then
        echo "conflict $proj  (缺少项目目录)" >&2
        conflict=$((conflict + 1))
        continue
    fi

    wt="$tmp/wt"
    rm -rf "$wt"
    if ! git -C "$dir" worktree add --detach "$wt" HEAD >/dev/null 2>&1; then
        echo "conflict $proj  (git worktree 失败)" >&2
        conflict=$((conflict + 1))
        continue
    fi

    ok=1
    while IFS= read -r p; do
        git -C "$wt" apply "$p" >/dev/null 2>&1 || { ok=0; break; }
    done < <(find "$REPO_DIR/patches/$proj" -name '*.patch' | sort)

    # --no-dereference: some projects keep .clang-format as a relative symlink
    # that only resolves inside the source tree.
    if [ "$ok" -eq 0 ]; then
        state="conflict"
    elif diff -r --no-dereference -x '.git' "$wt" "$dir" >/dev/null 2>&1; then
        if [ -z "$(git -C "$dir" status --porcelain)" ]; then
            state="pristine"
        else
            state="patched"
        fi
    else
        state="dirty"
    fi

    case "$state" in
        pristine) pristine=$((pristine + 1)) ;;
        patched)  patched=$((patched + 1)) ;;
        dirty)    dirty=$((dirty + 1)) ;;
        conflict) conflict=$((conflict + 1)) ;;
    esac

    if [ "$state" = "dirty" ]; then
        echo "dirty    $proj  (工作区有补丁之外的改动)"
        detail=$(diff -rq --no-dereference -x '.git' "$wt" "$dir" 2>&1 | head -20 || true)
        [ -n "$detail" ] && echo "$detail" | sed 's/^/           /'
    else
        echo "$state $proj"
    fi

    git -C "$dir" worktree remove --force "$wt" >/dev/null 2>&1 || true
done < <(cd "$REPO_DIR/patches" && find . -name '*.patch' | sed 's|^\./||; s|/[^/]*$||' | sort -u)

echo "== pristine=$pristine patched=$patched dirty=$dirty conflict=$conflict"
[ "$patched" -eq 0 ] && [ "$dirty" -eq 0 ] && [ "$conflict" -eq 0 ]
