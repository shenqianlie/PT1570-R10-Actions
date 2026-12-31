#!/bin/bash
# PT1570-H10-CU —— 直接使用上游官方板级支持（2026-12-07 第二步迁移）。
#
# 迁移前：本仓库注入自维护的 exp 变体（rtl9617c-pt1570-h10-cu-rtw89.dts +
# youhua_pt1570_h10_cu_rtw89_exp profile + platform.sh 白名单 + board.d/01_leds
# 与 02_network 注册）。
# 迁移后：板级 DTS / profile / platform.sh / board.d 全部由上游提供
# （rtl9617c-pt1570-h10-cu.dts + youhua_pt1570_h10_cu_2p5g，
#  compatible = youhua,pt1570-h10-cu-2p5g）。本脚本只做：
#   1) 硬断言上游官方资产覆盖了 exp 变体里所有关键点（缺一 fail fast）；
#   2) 注入仍需保留的个性化资产：apk 公钥、预置 wireless；
#   3) profile 包卫生：剥离与本仓库基线冲突的包。
set -e

ASSETS="${ASSET_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
REPO_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
SRC="$(pwd)"
DTS_DIR="$SRC/target/linux/taurus/dts"
IMG_DIR="$SRC/target/linux/taurus/image"
PLAT="$SRC/target/linux/taurus/base-files/lib/upgrade/platform.sh"
BOARD_D="$SRC/target/linux/taurus/base-files/etc/board.d"
RTL_PATCHES="$SRC/package/kernel/mac80211/patches/rtl"
DTS="$DTS_DIR/rtl9617c-pt1570-h10-cu.dts"
# 上游 7b7d607f (d8b97af) 把 H10 硬件定义拆到共享 dtsi，cu.dts 仅剩板级差异。
DTSI="$DTS_DIR/rtl9617c-pt1570-h10.dtsi"
COMPAT='youhua,pt1570-h10-cu-2p5g'
PROFILE='youhua_pt1570_h10_cu_2p5g'

echo "=== apply.sh (PT1570-H10-CU / upstream official board) ==="
echo "assets=$ASSETS src=$SRC"

# --- 0) 基线标记 ---
[ -f "$DTS_DIR/rtk-taurus.dtsi" ] \
  || { echo "ERROR: rtk-taurus.dtsi missing (not refactor baseline)" >&2; exit 1; }
[ -f "$DTSI" ] \
  || { echo "ERROR: $DTSI missing (source predates 7b7d607f DTS split)" >&2; exit 1; }
# 2026-12-03 upstream refactor renamed the rtw89 patches:
#   100->104 ap-firmware-variant, 101->105 factory-calibration,
#   102->111 8852c-ap-firmware-support, 103->121 add-8192xbe.
# Accept either naming so both rolling HEAD and pinned older SHAs build.
[ -f "$RTL_PATCHES/104-wifi-rtw89-ap-firmware-variant.patch" ] \
  || [ -f "$RTL_PATCHES/100-wifi-rtw89-ap-firmware-variant.patch" ] \
  || { echo "ERROR: rtw89 AP firmware variant patch missing (baseline too old)" >&2; exit 1; }
[ -f "$RTL_PATCHES/121-wifi-rtw89-add-8192xbe.patch" ] \
  || [ -f "$RTL_PATCHES/103-wifi-rtw89-add-8192xbe.patch" ] \
  || { echo "ERROR: rtw89 8192XB backports patch missing (baseline too old)" >&2; exit 1; }
[ -f "$SRC/package/firmware/rtw89-ap-firmware/Makefile" ] \
  || { echo "ERROR: rtw89-ap-firmware package missing (baseline too old)" >&2; exit 1; }
if [ -f "$RTL_PATCHES/132-wifi-rtw89-rtl9617c-wfo.patch" ]; then
  echo "  detected rtw89 WFO patch 132 (RX-path fixes)"
fi

# --- 1) 上游官方板级资产必须齐备（本仓库不再注入任何一项） ---
[ -f "$DTS" ] || { echo "ERROR: 上游官方 DTS 缺失 $DTS（source 早于 H10-CU 官方支持）" >&2; exit 1; }
# 多数硬件属性在拆分后的 dtsi；拼成单一视图供下面断言检查。
DT_ALL="$SRC/.pt1570-h10-cu-merged"
cat "$DTS" "$DTSI" > "$DT_ALL"
grep -q "compatible = \"$COMPAT\"" "$DTS" \
  || { echo "ERROR: 官方 DTS 根 compatible 首项不是 $COMPAT" >&2; exit 1; }
grep -q "define Device/$PROFILE" "$IMG_DIR/Makefile" \
  || { echo "ERROR: 上游 image/Makefile 缺 profile $PROFILE" >&2; exit 1; }
grep -q 'DEVICE_DTS := rtl9617c-pt1570-h10-cu' "$IMG_DIR/Makefile" \
  || { echo "ERROR: 上游 profile 未指向 rtl9617c-pt1570-h10-cu" >&2; exit 1; }
[ "$(grep -c "$COMPAT" "$PLAT")" -ge 2 ] \
  || { echo "ERROR: platform.sh 未在 check_image/do_upgrade 两个 case 里放行 $COMPAT" >&2; exit 1; }
grep -q "$COMPAT" "$BOARD_D/02_network" \
  || { echo "ERROR: board.d/02_network 未注册 $COMPAT（首启无 LAN/WAN）" >&2; exit 1; }
grep -q "$COMPAT" "$BOARD_D/01_leds" \
  || { echo "ERROR: board.d/01_leds 未注册 $COMPAT（面板灯无 netdev trigger）" >&2; exit 1; }
echo "  OK   上游官方 DTS / profile / platform.sh / board.d 覆盖 $COMPAT"

# --- 2) 官方 DTS 关键属性硬断言（等价于旧 exp DTS 的全部守卫） ---
# 2a) PCIe PERST#：缺了网卡永远停在 reset（POLL_COMPLIANCE，iw dev 空）。
grep -q 'reset-gpios = <&gpio_bank3 5 GPIO_ACTIVE_LOW>' "$DT_ALL" \
  || { echo "ERROR: 官方 DTS 缺 &pcie0 reset-gpios（5G PERST#）" >&2; exit 1; }
grep -q 'reset-gpios = <&gpio_bank3 6 GPIO_ACTIVE_LOW>' "$DT_ALL" \
  || { echo "ERROR: 官方 DTS 缺 &pcie1 reset-gpios（2.4G PERST#）" >&2; exit 1; }
grep -q 'irq-affinity = <1>' "$DT_ALL" && grep -q 'irq-affinity = <2>' "$DT_ALL" \
  || { echo "ERROR: 官方 DTS 缺 PCIe IRQ affinity" >&2; exit 1; }
# 2b) WiFi 前端：2.4G 无外置 FEM → iFEM rfe 50；5G 保持 RFE54。
awk '/&pcie0_port/{f=1} f && /realtek,rfe-type = <54>/{ok=1; exit} f && /^};/{exit} END{exit ok?0:1}' "$DT_ALL" \
  || { echo "ERROR: 官方 DTS 5G 节点必须 rfe-type = <54>" >&2; exit 1; }
awk '/&pcie1_port/{f=1} f && /realtek,rfe-type = <50>/{ok=1; exit} f && /^};/{exit} END{exit ok?0:1}' "$DT_ALL" \
  || { echo "ERROR: 官方 DTS 2.4G 节点必须 rfe-type = <50>（H10-CU iFEM，无外置 FEM）" >&2; exit 1; }
# 2c) XTAL 冷启动保留（上游把 113/123 折进 111/121，改 DTB 属性）。
awk '/&pcie0_port/{f=1} f && /realtek,preserve-xtal-si-ctrl/{ok=1; exit} f && /^};/{exit} END{exit ok?0:1}' "$DT_ALL" \
  || { echo "ERROR: 官方 DTS 5G 节点缺 realtek,preserve-xtal-si-ctrl（冷启动晶振被清）" >&2; exit 1; }
awk '/&pcie1_port/{f=1} f && /realtek,preserve-xtal-trim/{ok=1; exit} f && /^};/{exit} END{exit ok?0:1}' "$DT_ALL" \
  || { echo "ERROR: 官方 DTS 2.4G 节点缺 realtek,preserve-xtal-trim" >&2; exit 1; }
grep -q 'realtek,ap-firmware' "$DT_ALL" || { echo "ERROR: 官方 DTS 缺 realtek,ap-firmware" >&2; exit 1; }
for pair in \
  "111-wifi-rtw89-8852c-ap-firmware-support.patch:realtek,preserve-xtal-si-ctrl" \
  "121-wifi-rtw89-add-8192xbe.patch:realtek,preserve-xtal-trim"; do
  pf=${pair%%:*}; prop=${pair##*:}
  [ -f "$RTL_PATCHES/$pf" ] || { echo "ERROR: 上游补丁 $pf 缺失" >&2; exit 1; }
  grep -q "$prop" "$RTL_PATCHES/$pf" \
    || { echo "ERROR: 上游 $pf 丢了 DTB XTAL gate '$prop'" >&2; exit 1; }
done
# 2d) WFO：PE ATU 窗口必须从 Linux 内存隔离；NI 缓冲池布局走 DT 属性 gate。
#     旧上游：单个 pe-atu-shadow@fc00000 节点带 6 组 reg；
#     新上游（Linux 6.13+/7.x reserved_mem 只认首个 reg）：拆成 6 个单 reg 的
#     pe-atu-* no-map 子节点。两种形态都要完整覆盖 6 个 ATU 窗口。
if grep -q 'pe-atu-shadow@fc00000' "$DT_ALL"; then
  grep -q '0x1fc00000' "$DT_ALL" && grep -q 'no-map;' "$DT_ALL" \
    || { echo "ERROR: 官方 DTS 缺 pe-atu-shadow no-map（WFO ATU 窗口会踩 Linux 内存）" >&2; exit 1; }
else
  for pair in \
    'pe-atu-imem@fc00000:0x0fc00000' \
    'pe-atu-ni@10000000:0x10000000' \
    'pe-atu-radio0@11000000:0x11000000' \
    'pe-atu-radio1@12000000:0x12000000' \
    'pe-atu-dmalso@13000000:0x13000000' \
    'pe-atu-boot@1fc00000:0x1fc00000'; do
    node=${pair%%:*}; addr=${pair##*:}
    awk -v n="$node" -v a="$addr" '
      index($0, n) {in_node=1}
      in_node && index($0, a) {has_addr=1}
      in_node && /no-map;/ {has_nomap=1}
      in_node && /^[[:space:]]*};/ {if (!has_addr || !has_nomap) exit 1; in_node=0; has_addr=0; has_nomap=0; seen=1}
      END {exit seen ? 0 : 1}
    ' "$DT_ALL" \
      || { echo "ERROR: 官方 DTS 缺 $node no-map（WFO ATU 窗口会踩 Linux 内存）" >&2; exit 1; }
  done
fi
grep -q 'realtek,wifi-wfo-radios = <2>;' "$DT_ALL" \
  || { echo "ERROR: 官方 DTS &ni 缺 realtek,wifi-wfo-radios = <2>（NI/WFO 布局不一致 → 有线负载死机）" >&2; exit 1; }
NI_QM="$SRC/target/linux/taurus/files-6.18/drivers/net/ethernet/realtek/rtl9617c/ni/ni_qm.c"
[ -f "$NI_QM" ] || { echo "ERROR: ni_qm.c not found at $NI_QM" >&2; exit 1; }
grep -q 'realtek,wifi-wfo-radios' "$NI_QM" \
  || { echo "ERROR: 上游 ni_qm.c 未使用 DT gate（baseline 早于 342e346caa）" >&2; exit 1; }

# 2e) 2.5G 口：外置 RTL8221B，HisGMII + serdes-option-mode=1，netdev 名 lan1。
grep -q 'realtek,hisgmii' "$DT_ALL" && grep -q 'realtek,serdes-option-mode = <1>' "$DT_ALL" \
  || { echo "ERROR: 官方 DTS 缺 2.5G PHY HisGMII/serdes-option-mode" >&2; exit 1; }
grep -q 'phy-mode = "2500base-x"' "$DT_ALL" \
  || { echo "ERROR: 官方 DTS 缺 port@6 2500base-x（2.5G 口）" >&2; exit 1; }
# 2f) 面板灯：上游 PR#25（3208b1c）已把 LED_EPHY0 扶正为 2.5G 面板灯
#     （gpio_bank0 4 ACTIVE_LOW，01_leds 绑 lan1）；RJ45 口内灯仍由 RTL8221B
#     PHY LED engine 驱动（上游）。两者是不同物理灯，
#     面板灯 = GPIO EPHY0，jack lamp = PHY engine，不冲突。
grep -q 'label = "LED_EPHY0"' "$DT_ALL" \
  && grep -q 'gpios = <&gpio_bank0 4 GPIO_ACTIVE_LOW>' "$DT_ALL" \
  || { echo "ERROR: 官方 DTS 缺 2.5G 面板灯 LED_EPHY0（bank0 4 ACTIVE_LOW）" >&2; exit 1; }
# 2g) 温度：0xfffcd120 = -208.6C 会开机即 critical trip 关机，绝不能出现。
! grep -q 'deviation = <0xfffcd120>' "$DTS" \
  || { echo "ERROR: 官方 DTS 带致命 thermal 值 0xfffcd120" >&2; exit 1; }
grep -q 'deviation = <' "$DTS" || { echo "ERROR: 官方 DTS 未设置 thermal deviation" >&2; exit 1; }
echo "  INFO thermal deviation = $(grep -o 'deviation = <[^>]*>' "$DTS" | head -1)（官方值；exp 变体曾用 0xffffd120，刷机后请实测温度读数）"
# 2h) factory 校准单元（官方用 wifi_cal_5g / wifi_cal_2g）。
grep -q 'wifi-calibration@2000' "$DT_ALL" && grep -q 'wifi-calibration@3000' "$DT_ALL" \
  || { echo "ERROR: 官方 DTS 缺 wifi-calibration@2000/@3000" >&2; exit 1; }
[ "$(grep -c 'nvmem-cells = <&wifi_cal_' "$DT_ALL")" -ge 2 ] \
  || { echo "ERROR: 官方 DTS WiFi 节点未绑定校准 nvmem cell" >&2; exit 1; }
echo "  OK   官方 DTS 关键属性齐备（PERST#/rfe/XTAL/WFO/2.5G/灯/thermal/校准）"

# --- 2c) 2.4G / 5G WiFi 面板灯：上游 3208b1c+ 已把 LED 节点移到板级 cu.dts ---
# 上游 ea14dde6 在 rtl9617c-pt1570-h10-cu.dts 的 &wifi5g/&wifi2g 下注册
# LED_WLAN_5G/2G（GPIO8 active-low）。本仓库不再往共享 dtsi 插节点，
# 否则 cu.dts include dtsi 后会出现同名 label 双重定义。这里只做硬断言，
# 不注入任何运行时灯脚本。
for led in LED_WLAN_5G LED_WLAN_2G; do
  grep -q "label = \"$led\"" "$DTS" \
    || { echo "ERROR: 官方 cu.dts 缺 WiFi LED $led（上游基线过旧？）" >&2; exit 1; }
done
! grep -q 'LED_WLAN_5G' "$DTSI" \
  || { echo "ERROR: 共享 dtsi 仍含 LED_WLAN_*，会与 cu.dts 双重定义" >&2; exit 1; }
echo "  verified upstream WiFi LED nodes in cu.dts"

# --- 2c) 物理按键：上游 7b7d607f 已修正键码，纯断言 ---
# cu.dts 的 &pt1570_keys 已是 KEY_LIGHTS_TOGGLE(gpio3:7,100ms) + KEY_RFKILL(gpio3:3,100ms)。
grep -q 'linux,code = <KEY_LIGHTS_TOGGLE>;' "$DTS" \
  && grep -q 'linux,code = <KEY_RFKILL>;' "$DTS" \
  || { echo "ERROR: 上游 cu.dts 键码未与 R10 对齐" >&2; exit 1; }
! grep -q 'KEY_WPS_BUTTON\|KEY_WLAN' "$DTS" \
  || { echo "ERROR: 上游 cu.dts 仍有 WPS/WLAN 错误键码" >&2; exit 1; }
echo "  OK   H10-CU 键码上游已修正 (指示灯/无线, same as R10)"
RFKILL="$SRC/target/linux/taurus/base-files/etc/rc.button/rfkill"
[ -f "$RFKILL" ] || { echo "ERROR: 上游 rfkill 处理器缺失：$RFKILL" >&2; exit 1; }
grep -q 'wifi_rfkill_set' "$RFKILL" && grep -q 'wifi reload' "$RFKILL" \
  || { echo "ERROR: 上游 rfkill 处理器不是 WiFi 开关实现" >&2; exit 1; }


# --- 3) profile 包卫生 ---
# wpad-mbedtls：官方 profile 显式列出，而本仓库 Config.txt 固定 wpad-openssl，
# wpad-* 互相 PROVIDES/CONFLICTS，同时入选会让镜像组装冲突。
sed -i -E 's/(^|[[:space:]])(wpad-mbedtls)([[:space:]]|$)/ /g' "$IMG_DIR/Makefile"
! grep -qE '[[:space:]]wpad-mbedtls([[:space:]]|$)' "$IMG_DIR/Makefile" \
  || { echo "ERROR: profile 包卫生失败（wpad-mbedtls 仍在）" >&2; exit 1; }
grep -q 'kmod-rtl9617c-wfo' "$IMG_DIR/Makefile" \
  || { echo "ERROR: 官方 profile 丢 kmod-rtl9617c-wfo（WFO 硬件卸载没了）" >&2; exit 1; }
grep -q 'kmod-rtw89-8852ce' "$IMG_DIR/Makefile" && grep -q 'kmod-rtw89-8192xbe' "$IMG_DIR/Makefile" \
  || { echo "ERROR: 官方 profile 缺 rtw89 双卡 kmod" >&2; exit 1; }
echo "  OK   profile 包卫生：剥离 wpad-mbedtls，保留 wpad-openssl 基线"

# --- 4) apk repository signing keys（个性化保留项） ---
KEYS_SRC="$REPO_ROOT/scripts/apk-keys"
KEYS_DST="$SRC/files/etc/apk/keys"
mkdir -p "$KEYS_DST"
cp -f "$KEYS_SRC"/*.pem "$KEYS_DST"/
for k in openwrt-snapshots.pem immortalwrt-25.12.pem openwrt-25.12.pem; do
  [ -s "$KEYS_DST/$k" ] || { echo "ERROR: apk key $k not injected" >&2; exit 1; }
done
echo "  injected 3 apk keys (openwrt-snapshots + immortalwrt-25.12 + openwrt-25.12)"

# --- 5) 预置 wireless overlay（个性化保留项） ---
mkdir -p "$SRC/files/etc/config"
cp -f "$ASSETS/files/etc/config/wireless" "$SRC/files/etc/config/wireless"
grep -q "path 'soc/f4325000.pcie" "$SRC/files/etc/config/wireless" \
  || { echo "ERROR: wireless overlay injection failed" >&2; exit 1; }
echo "  injected wireless overlay"

# --- 6) 迁移后残留检查：exp 变体不得再出现在源码树里 ---
[ ! -f "$DTS_DIR/rtl9617c-pt1570-h10-cu-rtw89.dts" ] \
  || { echo "ERROR: exp DTS 仍被注入（应已彻底移除）" >&2; exit 1; }
! grep -q 'youhua_pt1570_h10_cu_rtw89_exp' "$IMG_DIR/Makefile" \
  || { echo "ERROR: exp profile 仍在 image/Makefile" >&2; exit 1; }
! grep -q 'youhua,pt1570-h10-cu-rtw89-exp' "$PLAT" \
  || { echo "ERROR: exp board 仍在 platform.sh 白名单" >&2; exit 1; }
! grep -q 'youhua,pt1570-h10-cu-rtw89-exp' "$BOARD_D/01_leds" \
  || { echo "ERROR: exp board 仍在 board.d/01_leds" >&2; exit 1; }
rm -f "$DT_ALL"
echo "  all injections verified (upstream official board + 2 项个性化资产)"
