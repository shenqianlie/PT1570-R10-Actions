#!/bin/bash
# 编译完整固件、整理 sysupgrade.itb 产物并执行镜像负载断言。
# 用法：bash "$GITHUB_WORKSPACE/scripts/wf-build-firmware.sh" /mnt/build_wrt
set -o pipefail
ROOT="${1:-/mnt/build_wrt}"
WS="${GITHUB_WORKSPACE:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$ROOT"

LOG="$WS/build.log"
mkdir -p "$WS/artifact"
: > "$LOG"
JOBS="${JOBS:-$(bash "$WS/scripts/wb-cache.sh" jobs "$ROOT")}"

echo "building firmware with -j$JOBS"
if make -j"$JOBS" 2>&1 | tee -a "$LOG"; then
  echo "PARALLEL_BUILD_OK=True"
else
  echo "::warning::parallel build failed, retrying with -j1 V=s"
  if ! make -j1 V=s 2>&1 | tee -a "$LOG"; then
    echo "::group::BUILD FAILED - last 150 lines"
    tail -n 150 "$LOG"
    echo "::endgroup::"
    exit 1
  fi
fi

echo "=== bin/targets/taurus/generic/ ==="
ls -lah bin/targets/taurus/generic/ 2>&1 || true
ITB=$(ls bin/targets/taurus/generic/*sysupgrade.itb 2>/dev/null | head -1)
[ -n "$ITB" ] || { echo "ERROR: sysupgrade.itb not produced" >&2; exit 1; }
# 遵循上游原始镜像命名（openwrt-/immortalwrt- 前缀 + profile + squashfs-sysupgrade），
# 仅追加北京时间后缀以区分两条入口与不同批次。
BUILD_TS="${BUILD_TS:-$(python3 -c 'from datetime import datetime, timezone, timedelta; print(datetime.now(timezone(timedelta(hours=8))).strftime("%Y%m%d-%H%M"))')}"
UPSTREAM_ITB="$(basename "$ITB")"
FW_NAME="${UPSTREAM_ITB%.itb}-${BUILD_TS}.itb"
FW_STEM="${FW_NAME%.itb}"
cp "$ITB" "$WS/artifact/$FW_NAME"

ROOTFS=$(ls -d build_dir/target-*/root-taurus* 2>/dev/null | head -1)
[ -n "$ROOTFS" ] || { echo "ERROR: rootfs dir not found for image verification" >&2; exit 1; }
bash "$WS/scripts/wf-verify-image.sh" "$ROOTFS" "$BOARD" "$COMPAT" "${VARIANT_VERIFY_IMAGE_EXTRA:-}"

FW_SHA256=$(sha256sum "$WS/artifact/$FW_NAME" | cut -d' ' -f1)
FW_SIZE=$(stat -c%s "$WS/artifact/$FW_NAME")
{
  echo "FW_NAME=$FW_NAME"
  echo "FW_STEM=$FW_STEM"
  echo "ARTIFACT_PREFIX=$FW_STEM"
  echo "FW_SHA256=$FW_SHA256"
  echo "FW_SIZE=$FW_SIZE"
} >> "$GITHUB_ENV"
echo "===== artifact (sysupgrade only) ====="
ls -lh "$WS/artifact"
