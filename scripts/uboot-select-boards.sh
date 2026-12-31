#!/bin/bash
# U-Boot 板级选择：both / 单板 → matrix JSON（输出 boards=... 到 GITHUB_OUTPUT）。
# 用法：BOARD=both bash scripts/uboot-select-boards.sh
set -euo pipefail
BOARD="${BOARD:-both}"
case "$BOARD" in
  both)
    BOARDS='["youhua-pt1570-h10-cu-2p5g","youhua-pt1570-r10-cu-4ge"]'
    ;;
  youhua-pt1570-r10)
    BOARDS='["youhua-pt1570-r10-cu-4ge"]'
    ;;
  youhua-pt1570-h10-cu-2p5g|youhua-pt1570-r10-cu-4ge)
    BOARDS=$(printf '["%s"]' "$BOARD")
    ;;
  *)
    echo "::error::未知板级 $BOARD" >&2
    exit 1
    ;;
esac
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  echo "boards=$BOARDS" >> "$GITHUB_OUTPUT"
fi
echo "  selected: $BOARDS"
