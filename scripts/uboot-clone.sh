#!/bin/bash
# 拉取固定 ref 的上游 U-Boot 源码（不接受漂移的 main 分支）。
# 用法：UBOOT_REF_INPUT=<留空取 pin> bash scripts/uboot-clone.sh <dest-dir>
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=uboot-pin.sh
source "$REPO_ROOT/scripts/uboot-pin.sh"
DEST="${1:?dest dir required}"
REF="${UBOOT_REF_INPUT:-$UBOOT_REF_DEFAULT}"
rm -rf "$DEST"
git init -q "$DEST"
git -C "$DEST" remote add origin "$UBOOT_REPO_URL"
if ! git -C "$DEST" fetch -q --depth=1 origin "$REF"; then
  echo "ERROR: 按 uboot_ref=$REF 拉取失败（不接受漂移的 $UBOOT_BRANCH）" >&2
  exit 1
fi
git -C "$DEST" checkout -q FETCH_HEAD
HEAD_SHA="$(git -C "$DEST" rev-parse HEAD)"
if [ -n "${GITHUB_ENV:-}" ]; then
  echo "UBOOT_DIR=$DEST" >> "$GITHUB_ENV"
  echo "UBOOT_HEAD=$HEAD_SHA" >> "$GITHUB_ENV"
fi
echo "  U-Boot HEAD = $HEAD_SHA (ref=$REF)"
