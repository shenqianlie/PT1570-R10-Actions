#!/bin/bash
# 两机型、两变体共用：拉取变体指定上游仓库的滚动 HEAD（不锁 SHA）。
# 仓库 URL 来自 scripts/build-variants.sh 的 VARIANT_CLONE_REPO（也可由第 3 参数覆盖）。
# QoS v2 由 crysister/rtl9617c-packages feed 的 qos-v2 子模块滚动跟踪 main（r10+）。
# 用法：bash scripts/wf-clone-source.sh /mnt/build_wrt [ref|40位SHA] [repo-url]
set -e
ROOT="${1:-/mnt/build_wrt}"
REF="${2:-refactor}"
REPO="${3:-https://github.com/lyq1996/rtl9617c-openwrt.git}"
[ -n "$REF" ] || REF='refactor'
[ -n "$REPO" ] || REPO='https://github.com/lyq1996/rtl9617c-openwrt.git'
cd "$ROOT"
git init -q
git remote add origin "$REPO"
git fetch -q --depth=1 origin "$REF" \
  || { echo "::error::failed to fetch source ref: $REF" >&2; exit 1; }
git checkout -q FETCH_HEAD
HASH=$(git rev-parse HEAD)
[ "${#HASH}" -eq 40 ] || { echo "::error::SOURCE_HASH invalid: $HASH" >&2; exit 1; }
{
  echo "SOURCE_HASH=$HASH"
  echo "SOURCE_REF=$REF"
} >> "$GITHUB_ENV"
echo "source: $HASH (ref=$REF)"
