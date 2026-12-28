#!/bin/bash
# 生成 Release 正文；文案按变体从 scripts/build-variants.sh 读取（单一事实源）。
# 用法：bash scripts/wf-release-body.sh [output-file]
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-release.txt}"
# shellcheck source=build-variants.sh
source "$ROOT/scripts/build-variants.sh"
variant_load "${VARIANT_NAME:-openwrt-xxmesh}"

expand() {
  local s="$1"
  s="${s//\$\{SOURCE_REF_INPUT\}/${SOURCE_REF_INPUT:-}}"
  s="${s//\$\{SOURCE_HASH\}/${SOURCE_HASH:-}}"
  s="${s//\$\{XXMESH_REF_INPUT\}/${XXMESH_REF_INPUT:-}}"
  s="${s//\$\{XXMESH_HASH\}/${XXMESH_HASH:-}}"
  printf '%s\n' "$s"
}

{
  echo "Firmware: \`${FW_NAME:-}\` — SHA256 \`${FW_SHA256:-}\`"
  echo "Build: \`${VARIANT_NAME}\` / \`${BOARD}\` / \`${BUILD_TS:-}\` (Asia/Shanghai)"
  echo "板级支持：上游官方（profile \`${PROFILE}\` / DTS \`${DTS}\` / compatible \`${COMPAT}\`），本仓库不再注入 exp 变体。"
  expand "$VARIANT_RELEASE_BASE"
  expand "$VARIANT_RELEASE_NOTE"
  echo 'IPTV offload: luci-app-rtl9617c-iptv-v2 (PE 0-CPU M2U + msd FCC/RTSP), rtp2httpd Web player, omcproxy L3 multicast — all enabled.'
  echo 'Argon theme: kenzok8 rolling HEAD (3.2.1+), no SHA pin; build asserts theme present in image.'
  echo 'Back up factory + current firmware before flashing. Revert by reflashing known-good ITB.'
} > "$OUT"
echo "release body written: $OUT"
