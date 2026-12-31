#!/bin/bash
# 解析单次构建的板型 + 变体参数，统一写入 GITHUB_ENV。
# 板型表：scripts/board-variants.sh；变体表：scripts/build-variants.sh
# 用法：BOARD=... VARIANT=... [SOURCE_REF_INPUT=...] [XXMESH_REF_INPUT=...] \
#       bash scripts/ci-resolve-params.sh
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=board-variants.sh
source "$ROOT/scripts/board-variants.sh"
# shellcheck source=build-variants.sh
source "$ROOT/scripts/build-variants.sh"

board_load "${BOARD:-}"
variant_load "${VARIANT:-openwrt-xxmesh}"

# 两板共用同一套脚本/配置/无线模板（板型参数由 board-variants.sh 驱动）。
CONFIG_FILE="$ROOT/scripts/Config-common.txt"
APPLY_SCRIPT="$ROOT/scripts/board-apply.sh"
VERIFY_SCRIPT="$ROOT/scripts/board-verify.sh"
for f in "$CONFIG_FILE" "$APPLY_SCRIPT" "$VERIFY_SCRIPT" "$ROOT/scripts/wireless.tpl"; do
  [ -f "$f" ] || { echo "::error::missing asset $f" >&2; exit 1; }
done
ASSET_HASH=$(python3 - "$ROOT" <<'PY'
import hashlib, os, sys
root = sys.argv[1]
files = [
    'scripts/board-variants.sh',
    'scripts/build-variants.sh',
    'scripts/board-apply.sh',
    'scripts/board-verify.sh',
    'scripts/board-verify.py',
    'scripts/wireless.tpl',
    'scripts/Config-common.txt',
    'scripts/config-xxmesh.txt',
    'scripts/config-assert-xxmesh.txt',
    'scripts/packages-required.txt',
    'scripts/packages-xxmesh.txt',
]
h = hashlib.sha256()
for rel in files:
    p = os.path.join(root, rel)
    h.update(rel.encode())
    with open(p, 'rb') as fh:
        h.update(hashlib.sha256(fh.read()).digest())
print(h.hexdigest())
PY
)

REF="${SOURCE_REF_INPUT:-}"
[ -n "$REF" ] || REF="$VARIANT_DEFAULT_REF"

# 构建时间后缀：优先用 select job 统一传入的 BUILD_TS（两板同批一致），
# 本地/单 job 运行未传入时才回退现场计算。
if [ -z "${BUILD_TS:-}" ]; then
  BUILD_TS="$(python3 -c 'from datetime import datetime, timezone, timedelta; print(datetime.now(timezone(timedelta(hours=8))).strftime("%Y%m%d-%H%M"))')"
fi

{
  echo "BOARD=$BOARD"
  echo "BUILD_TS=$BUILD_TS"
  echo "VARIANT_NAME=$VARIANT_NAME"
  echo "VARIANT_DESC=$VARIANT_DESC"
  echo "PROFILE=$BOARD_PROFILE"
  echo "DTS=$BOARD_DTS"
  echo "COMPAT=$BOARD_COMPAT"
  echo "BOARD_DTSI=$BOARD_DTSI"
  echo "BOARD_WIFI_TAG=$BOARD_WIFI_TAG"
  echo "CONFIG_FILE=$CONFIG_FILE"
  echo "APPLY_SCRIPT=$APPLY_SCRIPT"
  echo "VERIFY_SCRIPT=$VERIFY_SCRIPT"
  echo "SOURCE_REF_INPUT=$REF"
  echo "XXMESH_REF_INPUT=${XXMESH_REF_INPUT:-main}"
  echo "ASSET_HASH=$ASSET_HASH"
  # artifact 名称前缀：test_only / 构建早期失败时用确定性回退名；
  # 固件真正产出后由 wf-build-firmware.sh 用最终 FW_STEM 覆盖。
  echo "ARTIFACT_PREFIX=${VARIANT_NAME}-${BOARD}-${BUILD_TS}"
  echo "VARIANT_CLONE_SH=$VARIANT_CLONE_SH"
  echo "VARIANT_CLONE_REPO=$VARIANT_CLONE_REPO"
  echo "VARIANT_CONFIG_EXTRA=$VARIANT_CONFIG_EXTRA"
  echo "VARIANT_CONFIG_ASSERT=$VARIANT_CONFIG_ASSERT"
  echo "VARIANT_PACKAGES_FILE=$VARIANT_PACKAGES_FILE"
  echo "VARIANT_ADD_XXMESH=$VARIANT_ADD_XXMESH"
  echo "VARIANT_VERIFY_IMAGE_EXTRA=$VARIANT_VERIFY_IMAGE_EXTRA"
} >> "$GITHUB_ENV"

echo "board=$BOARD variant=$VARIANT_NAME profile=$BOARD_PROFILE dts=$BOARD_DTS ref=$REF"
echo "asset_hash=$ASSET_HASH"
