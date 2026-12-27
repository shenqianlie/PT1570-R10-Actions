#!/bin/bash
# 两机型共用：拉取 crysister/rtl9617c-immortalwrt@master 滚动 HEAD（不锁 SHA）。
# 与 wf-clone-source.sh 输出相同的 SOURCE_HASH / SOURCE_REF，供 wb-cache.sh 计算缓存键。
# 用法：bash scripts/wf-clone-immortalwrt.sh /mnt/build_wrt [ref|40位SHA]
set -e
ROOT="${1:-/mnt/build_wrt}"
REF="${2:-master}"
[ -n "$REF" ] || REF='master'
cd "$ROOT"
git init -q
git remote add origin https://github.com/crysister/rtl9617c-immortalwrt.git
git fetch -q --depth=1 origin "$REF" \
  || { echo "::error::failed to fetch ImmortalWrt source ref: $REF" >&2; exit 1; }
git checkout -q FETCH_HEAD
HASH=$(git rev-parse HEAD)
[ "${#HASH}" -eq 40 ] || { echo "::error::SOURCE_HASH invalid: $HASH" >&2; exit 1; }
{
  echo "SOURCE_HASH=$HASH"
  echo "SOURCE_REF=$REF"
} >> "$GITHUB_ENV"
echo "source: $HASH (ref=$REF)"
