#!/bin/bash
# 两机型共用：镜像负载公共基线 + 板级 / 组件硬断言（单一事实源）。
# 从原两条 workflow 的 Build firmware 步骤整体迁入，便于本地对解包后的 rootfs 直接验证。
# 用法：bash scripts/wf-verify-image.sh <rootfs-dir> [board] [compat] [extra-verify-sh]
#   board/compat 省略时只跑公共基线；extra-verify-sh 为变体专属断言脚本路径（可选）。
set -e
ROOT="${1:-}"
BOARD="${2:-}"
COMPAT="${3:-}"
EXTRA_VERIFY="${4:-${VARIANT_VERIFY_IMAGE_EXTRA:-}}"
[ -n "$ROOT" ] && [ -d "$ROOT" ] || { echo "ERROR: rootfs dir missing: $ROOT" >&2; exit 1; }

for k in openwrt-snapshots.pem immortalwrt-25.12.pem openwrt-25.12.pem; do
  [ -s "$ROOT/etc/apk/keys/$k" ] \
    || { echo "ERROR: 镜像缺 apk key $k" >&2; exit 1; }
  head -1 "$ROOT/etc/apk/keys/$k" | grep -q 'BEGIN PUBLIC KEY' \
    || { echo "ERROR: apk key $k 不是 PEM" >&2; exit 1; }
  echo "  OK   apk key: $k"
done

DF="$ROOT/etc/apk/repositories.d/distfeeds.list"
grep -q 'mirrors.pku.edu.cn/immortalwrt' "$DF" \
  || { echo "ERROR: 镜像缺北大 ImmortalWrt 源" >&2; exit 1; }
grep -q 'mirrors.tuna.tsinghua.edu.cn/openwrt/releases/25.12.0' "$DF" \
  || { echo "ERROR: 镜像缺清华 OpenWrt 25.12.0 源" >&2; exit 1; }
echo "  OK   国内双镜像源（ImmortalWrt + OpenWrt）"

CG="$ROOT/bin/config_generate"
grep -q "zonename='Asia/Shanghai'" "$CG" \
  || { echo "ERROR: 镜像时区不是 Asia/Shanghai" >&2; exit 1; }
grep -q "system.ntp.server='cn.ntp.org.cn'" "$CG" \
  || { echo "ERROR: 镜像缺 cn.ntp.org.cn" >&2; exit 1; }
grep -q "system.ntp.server='ntp.fudan.edu.cn'" "$CG" \
  || { echo "ERROR: 镜像缺 ntp.fudan.edu.cn" >&2; exit 1; }
grep -qF 'lan) ipad=${ipaddr:-"192.168.1.1"} ;;' "$CG" \
  || { echo "ERROR: 镜像默认 LAN IP 不是 192.168.1.1（两机型统一）" >&2; exit 1; }
echo "  OK   上海时区 + 双 NTP + LAN 192.168.1.1"

grep -q "dispModel+' ('+portClass+' , '+mhzText+' , '+cpuUse+')'" \
  "$ROOT/www/luci-static/resources/view/status/include/10_system.js" \
  || { echo "ERROR: 首页型号未显示 网口类别/频率/占用" >&2; exit 1; }
! grep -q "_('CPU 使用率')" \
  "$ROOT/www/luci-static/resources/view/status/include/10_system.js" \
  || { echo "ERROR: 首页仍保留独立 CPU 使用率行" >&2; exit 1; }
grep -q 'available_governors' "$ROOT/usr/share/rpcd/ucode/luci.rtl9617c-system" \
  || { echo "ERROR: 调频状态源缺 available_governors" >&2; exit 1; }
echo "  OK   首页型号(网口类别/频率/占用) + 调频状态源"

LD="$ROOT/etc/uci-defaults/98-pt15xx-lan-dhcp"
[ -s "$LD" ] || { echo "ERROR: 镜像缺 LAN+DHCP 首启脚本" >&2; exit 1; }
grep -q "dhcp.lan.dhcpv4='server'" "$LD" \
  || { echo "ERROR: 镜像未启用 DHCPv4 server" >&2; exit 1; }
grep -q "network.lan.ipaddr='192.168.1.1/24'" "$LD" \
  || { echo "ERROR: 首启脚本未把 LAN 迁移到 192.168.1.1/24" >&2; exit 1; }
echo "  OK   LAN+DHCPv4 首启脚本"
WF="$ROOT/etc/config/wireless"
if [ -f "$WF" ]; then
  grep -qE "^[[:space:]]*option ssid 'PT1570-[A-Za-z0-9-]+-(5G|2\\.4G)'$" "$WF" \
    || { echo "ERROR: WiFi SSID 未按 型号+频段 命名" >&2; exit 1; }
  enc_n=$(grep -c "option encryption 'none'" "$WF" || true)
  [ "$enc_n" -ge 2 ] || { echo "ERROR: WiFi 默认未设为不加密（encryption none）" >&2; exit 1; }
  ! grep -q "option key" "$WF" \
    || { echo "ERROR: 开放网络不应残留 option key" >&2; exit 1; }
  echo "  OK   WiFi SSID 型号+频段 / 默认不加密"
fi

# fullcone NAT：两机型统一（内核模块 + 上游 firewall4 fullcone patch）
if grep -q '^P:kmod-nft-fullcone$' "$ROOT/lib/apk/db/installed" 2>/dev/null \
   || ls "$ROOT"/etc/modules.d/*fullcone* >/dev/null 2>&1 \
   || find "$ROOT" -name 'nft_fullcone*.ko' -print -quit 2>/dev/null | grep -q .; then
  echo "  OK   fullcone NAT (kmod-nft-fullcone)"
else
  echo "ERROR: 镜像缺 kmod-nft-fullcone（两机型统一 fullcone NAT）" >&2
  exit 1
fi

echo "  OK   两机型公共镜像基线全部通过"

# ---- Argon 主题：kenzok8 feed 提供，上游 PR#18 删了该 feed，须确认打包进镜像 ----
[ -d "$ROOT/www/luci-static/argon" ] \
  || { echo "ERROR: 镜像缺 Argon 主题静态目录 /www/luci-static/argon（检查 kenzok8 feed）" >&2; exit 1; }
echo "  OK   Argon theme present in image: /www/luci-static/argon"

# ---- IPTV 卸载：v2 / m2u-joiner / msd / rtp2httpd / 上游 zh-cn 语言包 ----
[ -f "$ROOT/etc/config/rtl9617c_iptv_v2" ] \
  || { echo "ERROR: 镜像缺 /etc/config/rtl9617c_iptv_v2（IPTV v2 未打包）" >&2; exit 1; }
[ -x "$ROOT/usr/sbin/rtl9617c-iptv-m2u-joiner" ] \
  || { echo "ERROR: 镜像缺 PE 0-CPU M2U joiner" >&2; exit 1; }
[ -x "$ROOT/usr/sbin/rtl9617c-iptv-msd" ] \
  || { echo "ERROR: 镜像缺 IPTV msd (FCC/RTSP)" >&2; exit 1; }
[ -x "$ROOT/usr/bin/rtp2httpd" ] \
  || { echo "ERROR: 镜像缺 /usr/bin/rtp2httpd（rtp2httpd 子选项未打包）" >&2; exit 1; }
[ -f "$ROOT/etc/config/rtp2httpd" ] \
  || { echo "ERROR: 镜像缺 /etc/config/rtp2httpd" >&2; exit 1; }
[ -s "$ROOT/usr/lib/lua/luci/i18n/rtl9617c-iptv-v2.zh-cn.lmo" ] \
  || { echo "ERROR: 镜像缺上游 IPTV v2 zh-cn 语言包 (.lmo)" >&2; exit 1; }
echo "  OK   IPTV offload + zh-cn i18n present in image (v2 + m2u-joiner + msd + rtp2httpd)"

# ---- QoS v2 r10+：OAF 括号解析修复 + PFC unsupported 修复 ----
grep -q 'split_oaf_blocks' "$ROOT/usr/share/ucode/rtl9617c/qos_v2.uc" \
  || { echo "ERROR: qos_v2.uc 缺 split_oaf_blocks（需 qos-v2 r10+）" >&2; exit 1; }
grep -q 'split_oaf_blocks' "$ROOT/usr/share/ucode/rtl9617c/qos_v2_hw.uc" \
  || { echo "ERROR: qos_v2_hw.uc 缺 split_oaf_blocks（需 qos-v2 r10+）" >&2; exit 1; }
grep -q 'out.unsupported = true' "$ROOT/usr/share/ucode/rtl9617c/qos_v2_hw.uc" \
  || { echo "ERROR: qos_v2_hw.uc 缺 PFC unsupported 修复" >&2; exit 1; }
echo "  OK   QoS v2 r10+ OAF 解析修复 + PFC unsupported 已对齐"

# ---- rtw89 AP 固件：FIT 内 squashfs 已压缩，直接检查 rootfs 目录 ----
for fw in rtw8852c_ap_fw.bin rtw8192xb_ap_fw.bin; do
  [ -s "$ROOT/lib/firmware/rtw89/$fw" ] \
    || { echo "ERROR: 镜像缺 rtw89 AP 固件 $fw" >&2; exit 1; }
  echo "  OK   镜像 rtw89 固件: $fw"
done

# ---- 板级断言：board.d 注册 + R10 面板灯反向绑定 ----
if [ -n "$COMPAT" ]; then
  grep -q "$COMPAT" "$ROOT/etc/board.d/01_leds" \
    || { echo "ERROR: 镜像 board.d/01_leds 未注册 $COMPAT（面板灯无 netdev trigger）" >&2; exit 1; }
  grep -q "$COMPAT" "$ROOT/etc/board.d/02_network" \
    || { echo "ERROR: 镜像 board.d/02_network 未注册 $COMPAT（首启无 LAN/WAN）" >&2; exit 1; }
fi
if [ "$BOARD" = 'pt1570-r10' ]; then
  for kw in 'lan1" "LAN1" "LED_EPHY3' 'lan4" "LAN4" "LED_EPHY0' 'wan" "WAN" "LED_PPP_G'; do
    grep -qF "$kw" "$ROOT/etc/board.d/01_leds" \
      || { echo "ERROR: 官方 01_leds 缺 R10 关键绑定 $kw" >&2; exit 1; }
  done
  [ ! -e "$ROOT/etc/uci-defaults/99-pt1570-r10-leds" ] \
    || { echo "ERROR: 99-pt1570-r10-leds 不应再进镜像" >&2; exit 1; }
  echo "  OK   R10 面板灯：官方 01_leds 反向绑定 + DTS 电源灯（无自维护脚本）"
elif [ -n "$BOARD" ]; then
  echo "  OK   $BOARD 面板灯：官方 01_leds（无自维护灯脚本）"
fi

# ---- 变体专属断言（如 xxmesh）----
if [ -n "$EXTRA_VERIFY" ]; then
  bash "${EXTRA_VERIFY}" "$ROOT"
fi

echo "  OK   镜像负载全部断言通过"
