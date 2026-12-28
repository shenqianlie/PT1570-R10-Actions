#!/bin/bash
# PT1570-R10-Actions DIY script part 2 (After Update feeds / Load custom configuration)
# 参照 P3TERX/Actions-OpenWrt 的两段钩子约定：注入板级资产、公共基线与变体组件。
# 用法：bash "$GITHUB_WORKSPACE/scripts/diy-part2.sh" /mnt/build_wrt
set -e
ROOT="${1:-/mnt/build_wrt}"
WS="${GITHUB_WORKSPACE:-$(cd "$(dirname "$0")/.." && pwd)}"

cd "$ROOT"

echo "STEP: apply board assets ($BOARD)"
bash "$APPLY_SCRIPT"

echo "STEP: apply common PT15xx baseline"
# 两机型统一：时区/NTP/三公钥/国内双镜像源/LuCI 首页温度与型号内 CPU 占用
bash "$WS/scripts/apply-common-system.sh" "$ROOT"

if [ "${VARIANT_ADD_XXMESH:-0}" = '1' ]; then
  echo "STEP: integrate xxmesh (ZMesh) for variant=$VARIANT_NAME"
  bash "$WS/scripts/wf-add-xxmesh.sh" "$ROOT" "${XXMESH_REF_INPUT:-}"
fi
