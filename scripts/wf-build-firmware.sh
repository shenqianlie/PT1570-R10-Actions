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
cp "$ITB" "$WS/artifact/${BOARD}-sysupgrade.itb"

ROOTFS=$(ls -d build_dir/target-*/root-taurus* 2>/dev/null | head -1)
[ -n "$ROOTFS" ] || { echo "ERROR: rootfs dir not found for image verification" >&2; exit 1; }
bash "$WS/scripts/wf-verify-image.sh" "$ROOTFS" "$BOARD" "$COMPAT" "${VARIANT_VERIFY_IMAGE_EXTRA:-}"

FW_SHA256=$(sha256sum "$WS/artifact/${BOARD}-sysupgrade.itb" | cut -d' ' -f1)
echo "FW_SHA256=$FW_SHA256" >> "$GITHUB_ENV"
echo "===== artifact (sysupgrade only) ====="
ls -lh "$WS/artifact"
