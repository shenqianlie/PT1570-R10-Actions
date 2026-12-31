#!/bin/bash
# U-Boot 板级 profile：stock 摘要来自上游 board json，灯表/护栏/tag 前缀按板映射。
# 用法：BOARD=<board> bash scripts/uboot-resolve-board.sh <uboot-src-dir>
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
U="${1:?uboot dir required}"
: "${BOARD:?BOARD required}"
WS="${GITHUB_WORKSPACE:-$REPO_ROOT}"
J="$U/tools/release/boards/$BOARD.json"
[ -f "$J" ] || { echo "::error::上游缺 $J（ref 不兼容？）" >&2; exit 1; }
STOCK_SHA256=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["stock_sha256"])' "$J")
STOCK_B64="uboot/stocks/$BOARD/stock-mtd0.bin.b64"
case "$BOARD" in
  youhua-pt1570-h10-cu-2p5g)
    LAMP_DESC=board/youhua/pt1570-h10-cu/desc-2p5g.c
    LAMP_GUARD=uboot/tools/verify_cu_leds.py
    TAG_BASE=PT1570-H10-2P5G-CU-uboot
    ;;
  youhua-pt1570-r10-cu-4ge)
    LAMP_DESC=board/youhua/pt1570-r10-cu/desc-4ge.c
    LAMP_GUARD=uboot/tools/verify_r10_leds.py
    TAG_BASE=PT1570-R10-4GE-CU-uboot
    ;;
  *)
    echo "::error::未知板级 $BOARD" >&2
    exit 1
    ;;
esac
[ -f "$WS/$STOCK_B64" ] || { echo "::error::缺 stock 资产 $STOCK_B64" >&2; exit 1; }
[ -f "$WS/$LAMP_GUARD" ] || { echo "::error::缺灯表护栏 $LAMP_GUARD" >&2; exit 1; }
if [ -n "${GITHUB_ENV:-}" ]; then
  {
    echo "STOCK_SHA256=$STOCK_SHA256"
    echo "STOCK_B64=$STOCK_B64"
    echo "LAMP_DESC=$LAMP_DESC"
    echo "LAMP_GUARD=$LAMP_GUARD"
    echo "TAG_BASE=$TAG_BASE"
  } >> "$GITHUB_ENV"
fi
echo "  BOARD=$BOARD  STOCK=$STOCK_B64  SHA=$STOCK_SHA256  TAG=$TAG_BASE"
