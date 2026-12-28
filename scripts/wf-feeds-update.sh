#!/bin/bash
# P3TERX "Load custom feeds" 阶段：先调用 diy-part1.sh 调整 feeds.conf.default，
# 再执行 feeds update -a；失败时输出精简错误诊断（沿用原 wf-feeds.sh 的 trap）。
# 用法：cd /mnt/build_wrt && bash "$GITHUB_WORKSPACE/scripts/wf-feeds-update.sh"
set -e
WS="${GITHUB_WORKSPACE:-$(cd "$(dirname "$0")/.." && pwd)}"
LOG="$WS/step-feeds-update.log"
: > "$LOG"
exec > >(tee -a "$LOG") 2>&1
trap '
  rc=$?
  if [ "$rc" -ne 0 ]; then
    sleep 1
    echo "::group::FEEDS UPDATE FAILED (exit $rc) - last 80 lines"
    tail -n 80 "$LOG"
    echo "::endgroup::"
    last_step=$(grep "^STEP:" "$LOG" | tail -n 1)
    echo "::error::失败前最后进度: ${last_step:-未知}"
    grep -E "fatal:|error:|Error [0-9]|ERROR|No such file|not found|Failed|failed|denied|timed out|refusing" "$LOG" \
      | grep -v "::error::" | tail -n 6 | tr -d "\r" | while IFS= read -r l; do
          echo "::error::${l//%/%25}"
        done
  fi
' EXIT

P1_SH="${1:-${DIY_P1_SH:-$WS/scripts/diy-part1.sh}}"
echo "STEP: diy-part1.sh (feeds.conf.default before update)"
bash "$P1_SH"
echo "STEP: feeds update -a"
./scripts/feeds update -a
