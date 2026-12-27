#!/bin/bash
# 两机型共用：把 xxxpush/xxmesh（ZMesh 主控端 + LuCI 界面 + 简体中文语言包）
# 并入 OpenWrt/ImmortalWrt 源码树 package/，由 make defconfig 自动发现。
# 上游 zmesh.config 默认 option enabled '0'，首次启动不接管本机 Wi-Fi、不改预置 SSID/加密。
# 用法：bash scripts/wf-add-xxmesh.sh /mnt/build_wrt [ref|40位SHA]
set -e
ROOT="${1:-/mnt/build_wrt}"
REF="${2:-main}"
[ -n "$REF" ] || REF='main'
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/xxmesh"
git init -q "$TMP/xxmesh"
git -C "$TMP/xxmesh" remote add origin https://github.com/xxxpush/xxmesh.git
git -C "$TMP/xxmesh" fetch -q --depth=1 origin "$REF" \
  || { echo "::error::failed to fetch xxmesh ref: $REF" >&2; exit 1; }
git -C "$TMP/xxmesh" checkout -q FETCH_HEAD
HASH=$(git -C "$TMP/xxmesh" rev-parse HEAD)
[ "${#HASH}" -eq 40 ] || { echo "::error::XXMESH_HASH invalid: $HASH" >&2; exit 1; }

# 硬断言：默认禁用 + 上游简体中文 PO 齐备，避免接管预置 wireless
grep -q "option enabled '0'" "$TMP/xxmesh/zmesh/files/zmesh.config" \
  || { echo "::error::xxmesh zmesh.config 默认 enabled 不是 0（会覆盖预置 Wi-Fi）" >&2; exit 1; }
[ -s "$TMP/xxmesh/luci-app-zmesh/po/zh_Hans/zmesh.po" ] \
  || { echo "::error::xxmesh 缺 po/zh_Hans/zmesh.po（无简体中文语言包）" >&2; exit 1; }
[ -f "$TMP/xxmesh/zmesh/Makefile" ] && [ -f "$TMP/xxmesh/luci-app-zmesh/Makefile" ] \
  || { echo "::error::xxmesh 包 Makefile 缺失" >&2; exit 1; }

rm -rf "$ROOT/package/zmesh" "$ROOT/package/luci-app-zmesh"
mkdir -p "$ROOT/package"
cp -a "$TMP/xxmesh/zmesh" "$ROOT/package/zmesh"
cp -a "$TMP/xxmesh/luci-app-zmesh" "$ROOT/package/luci-app-zmesh"
[ -f "$ROOT/package/zmesh/Makefile" ] && [ -f "$ROOT/package/luci-app-zmesh/Makefile" ] \
  || { echo "::error::xxmesh 注入 package/ 失败" >&2; exit 1; }

{
  echo "XXMESH_HASH=$HASH"
  echo "XXMESH_REF=$REF"
} >> "$GITHUB_ENV"
echo "  OK   xxmesh $HASH (ref=$REF) -> package/zmesh + package/luci-app-zmesh (enabled=0 by default)"
