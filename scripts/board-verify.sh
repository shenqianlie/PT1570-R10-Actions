#!/bin/bash
# 两机型共用板级静态断言入口：加载板型参数表后调用 board-verify.py。
# 用法：cd /mnt/build_wrt && BOARD=pt1570-r10 bash "$GITHUB_WORKSPACE/scripts/board-verify.sh"
set -e
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=board-variants.sh
source "$REPO_ROOT/scripts/board-variants.sh"
board_load "${BOARD:?BOARD required (board-variants.sh)}"
export BOARD BOARD_PROFILE BOARD_DTS BOARD_COMPAT BOARD_DTSI BOARD_WIFI_TAG REPO_ROOT
exec python3 "$REPO_ROOT/scripts/board-verify.py"
