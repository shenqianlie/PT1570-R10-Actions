#!/bin/bash
# xxmesh 变体镜像断言：控制端 + LuCI + 简体中文语言包 + 默认禁用。
# 由 wf-verify-image.sh 通过 VARIANT_VERIFY_IMAGE_EXTRA 调用。
# 用法：bash scripts/wf-verify-xxmesh.sh <rootfs-dir>
set -e
ROOT="${1:-}"
[ -n "$ROOT" ] && [ -d "$ROOT" ] || { echo "ERROR: rootfs dir missing: $ROOT" >&2; exit 1; }

[ -x "$ROOT/usr/sbin/zmeshd" ] \
  || { echo "ERROR: 镜像缺 /usr/sbin/zmeshd（xxmesh 主控未打包）" >&2; exit 1; }
[ -x "$ROOT/usr/bin/zmesh-ctl" ] \
  || { echo "ERROR: 镜像缺 /usr/bin/zmesh-ctl" >&2; exit 1; }
[ -s "$ROOT/usr/lib/libzmeshd_ir.so" ] \
  || { echo "ERROR: 镜像缺 /usr/lib/libzmeshd_ir.so" >&2; exit 1; }
[ -f "$ROOT/etc/config/zmesh" ] \
  || { echo "ERROR: 镜像缺 /etc/config/zmesh" >&2; exit 1; }
grep -q "option enabled '0'" "$ROOT/etc/config/zmesh" \
  || { echo "ERROR: xxmesh 默认未禁用（会改写预置 wireless/SSID）" >&2; exit 1; }
[ -f "$ROOT/www/luci-static/resources/view/zmesh/overview.js" ] \
  || { echo "ERROR: 镜像缺 luci-app-zmesh 视图 overview.js" >&2; exit 1; }
[ -f "$ROOT/usr/share/luci/menu.d/luci-app-zmesh.json" ] \
  || { echo "ERROR: 镜像缺 luci-app-zmesh 菜单" >&2; exit 1; }
# 上游 luci.zmesh 为 100644（rpcd ucode 由 ucode 解释器加载，无需可执行位）
[ -s "$ROOT/usr/share/rpcd/ucode/luci.zmesh" ] \
  || { echo "ERROR: 镜像缺 luci.zmesh rpcd ucode 后端" >&2; exit 1; }
find "$ROOT" -name 'zmesh.zh-cn.lmo' | grep -q . \
  || { echo "ERROR: 镜像缺 xxmesh 简体中文语言包 zmesh.zh-cn.lmo" >&2; exit 1; }
echo "  OK   xxmesh 全组件 + zh-cn 已打包（/etc/config/zmesh enabled=0，不接管预置 Wi-Fi）"
