#!/bin/bash
# PT1570-R10 —— 直接使用上游官方板级支持（2026-12-07 第二步迁移）。
#
# 迁移前：本仓库注入自维护的 exp 变体（rtl9617c-pt1570-r10-rtw89.dts +
# youhua_pt1570_r10_rtw89_exp profile + platform.sh 白名单 + board.d 注册 +
# 99-pt1570-r10-leds + pt1570-usb-vbus）。
# 迁移后：板级 DTS / device profile / platform.sh / board.d 全部由上游
# lyq1996/rtl9617c-openwrt 提供（rtl9617c-pt1570-r10-4ge.dts +
# youhua_pt1570_r10_4ge，compatible = youhua,pt1570-r10-4ge）。本脚本只做
#   1) 硬断言上游官方资产确实覆盖了 exp 变体里所有关键点（缺一 fail fast）；
#   2) 注入仍然需要保留的个性化资产：apk 公钥、预置 wireless、共享 140 补丁；
#   3) profile 包卫生：剥离上游 profile 里与本仓库基线冲突/不可用的包。
set -e

ASSETS="${ASSET_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
REPO_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
SRC="$(pwd)"
DTS_DIR="$SRC/target/linux/taurus/dts"
IMG_DIR="$SRC/target/linux/taurus/image"
PLAT="$SRC/target/linux/taurus/base-files/lib/upgrade/platform.sh"
BOARD_D="$SRC/target/linux/taurus/base-files/etc/board.d"
RTL_DIR="$SRC/package/kernel/mac80211/patches/rtl"
DTS="$DTS_DIR/rtl9617c-pt1570-r10-4ge.dts"
COMPAT='youhua,pt1570-r10-4ge'
PROFILE='youhua_pt1570_r10_4ge'

echo "=== apply.sh (PT1570-R10 / upstream official board) ==="
echo "assets=$ASSETS src=$SRC"

# --- 0) 基线标记：必须是带 pcie0_port 的 refactor 树 ---
[ -f "$DTS_DIR/rtk-taurus.dtsi" ] || { echo "ERROR: rtk-taurus.dtsi missing (not refactor baseline)" >&2; exit 1; }
grep -q 'pcie0_port:' "$DTS_DIR/rtk-taurus.dtsi" \
  || { echo "ERROR: pcie0_port missing (baseline older than 2df200550b73)" >&2; exit 1; }
[ -f "$SRC/package/firmware/rtw89-ap-firmware/Makefile" ] \
  || { echo "ERROR: rtw89-ap-firmware package missing (baseline older than 299da19e2ea6)" >&2; exit 1; }

# --- 1) 上游官方板级资产必须齐备（本仓库不再注入任何一项） ---
[ -f "$DTS" ] || { echo "ERROR: 上游官方 DTS 缺失 $DTS（source 早于 PT1570-R10 官方支持）" >&2; exit 1; }
grep -q "compatible = \"$COMPAT\"" "$DTS" \
  || { echo "ERROR: 官方 DTS 根 compatible 首项不是 $COMPAT" >&2; exit 1; }
grep -q "define Device/$PROFILE" "$IMG_DIR/Makefile" \
  || { echo "ERROR: 上游 image/Makefile 缺 profile $PROFILE" >&2; exit 1; }
grep -q 'DEVICE_DTS := rtl9617c-pt1570-r10-4ge' "$IMG_DIR/Makefile" \
  || { echo "ERROR: 上游 profile 未指向 rtl9617c-pt1570-r10-4ge" >&2; exit 1; }
[ "$(grep -c "$COMPAT" "$PLAT")" -ge 2 ] \
  || { echo "ERROR: platform.sh 未在 check_image/do_upgrade 两个 case 里放行 $COMPAT" >&2; exit 1; }
grep -q "$COMPAT" "$BOARD_D/02_network" \
  || { echo "ERROR: board.d/02_network 未注册 $COMPAT（首启无 LAN/WAN）" >&2; exit 1; }
grep -q "$COMPAT" "$BOARD_D/01_leds" \
  || { echo "ERROR: board.d/01_leds 未注册 $COMPAT（面板灯无 netdev trigger）" >&2; exit 1; }
# 官方 01_leds 的 R10 灯序必须与网友实机验证一致：MAC port 与面板丝印相反，
# 所以 lan1->LED_EPHY3 … lan4->LED_EPHY0（与被删除的 99-pt1570-r10-leds 等价）。
for pair in 'lan1" "LAN1" "LED_EPHY3' 'lan2" "LAN2" "LED_EPHY2' \
            'lan3" "LAN3" "LED_EPHY1' 'lan4" "LAN4" "LED_EPHY0'; do
  grep -qF "$pair" "$BOARD_D/01_leds" \
    || { echo "ERROR: 官方 01_leds 缺 R10 反向灯序绑定（$pair）" >&2; exit 1; }
done
echo "  OK   上游官方 DTS / profile / platform.sh / board.d 覆盖 $COMPAT"

# --- 2) 官方 DTS 关键属性硬断言（等价于旧 exp DTS 的全部守卫） ---
# 2a) PCIe PERST#：缺了网卡永远停在 reset（POLL_COMPLIANCE，iw dev 空）。
grep -q 'reset-gpios = <&gpio_bank3 5 GPIO_ACTIVE_LOW>' "$DTS" \
  || { echo "ERROR: 官方 DTS 缺 &pcie0 reset-gpios（5G PERST#）" >&2; exit 1; }
grep -q 'reset-gpios = <&gpio_bank3 6 GPIO_ACTIVE_LOW>' "$DTS" \
  || { echo "ERROR: 官方 DTS 缺 &pcie1 reset-gpios（2.4G PERST#）" >&2; exit 1; }
grep -q 'irq-affinity = <1>' "$DTS" && grep -q 'irq-affinity = <2>' "$DTS" \
  || { echo "ERROR: 官方 DTS 缺 PCIe IRQ affinity" >&2; exit 1; }
# 2b) WiFi 前端：2.4G 无外置 FEM → iFEM rfe 50；5G 保持 RFE54。
awk '/&pcie0_port/{f=1} f && /realtek,rfe-type = <54>/{ok=1; exit} f && /^};/{exit} END{exit ok?0:1}' "$DTS" \
  || { echo "ERROR: 官方 DTS 5G 节点必须 rfe-type = <54>" >&2; exit 1; }
awk '/&pcie1_port/{f=1} f && /realtek,rfe-type = <50>/{ok=1; exit} f && /^};/{exit} END{exit ok?0:1}' "$DTS" \
  || { echo "ERROR: 官方 DTS 2.4G 节点必须 rfe-type = <50>（R10 iFEM，无外置 FEM）" >&2; exit 1; }
# 2c) XTAL 冷启动保留（上游把 113/123 折进 111/121，改 DTB 属性）。
awk '/&pcie0_port/{f=1} f && /realtek,preserve-xtal-si-ctrl/{ok=1; exit} f && /^};/{exit} END{exit ok?0:1}' "$DTS" \
  || { echo "ERROR: 官方 DTS 5G 节点缺 realtek,preserve-xtal-si-ctrl（冷启动晶振被清）" >&2; exit 1; }
awk '/&pcie1_port/{f=1} f && /realtek,preserve-xtal-trim/{ok=1; exit} f && /^};/{exit} END{exit ok?0:1}' "$DTS" \
  || { echo "ERROR: 官方 DTS 2.4G 节点缺 realtek,preserve-xtal-trim" >&2; exit 1; }
grep -q 'realtek,ap-firmware' "$DTS" || { echo "ERROR: 官方 DTS 缺 realtek,ap-firmware" >&2; exit 1; }
for pair in \
  "111-wifi-rtw89-8852c-ap-firmware-support.patch:realtek,preserve-xtal-si-ctrl" \
  "121-wifi-rtw89-add-8192xbe.patch:realtek,preserve-xtal-trim"; do
  pf=${pair%%:*}; prop=${pair##*:}
  [ -f "$RTL_DIR/$pf" ] || { echo "ERROR: 上游补丁 $pf 缺失" >&2; exit 1; }
  grep -q "$prop" "$RTL_DIR/$pf" \
    || { echo "ERROR: 上游 $pf 丢了 DTB XTAL gate '$prop'" >&2; exit 1; }
done
# 2d) WFO：pe-atu-shadow 隔离 PE ATU 窗口；NI 缓冲池布局走 DT 属性 gate。
grep -q 'pe-atu-shadow@fc00000' "$DTS" && grep -q '0x1fc00000' "$DTS" \
  && grep -q 'no-map;' "$DTS" \
  || { echo "ERROR: 官方 DTS 缺 pe-atu-shadow no-map（WFO ATU 窗口会踩 Linux 内存）" >&2; exit 1; }
grep -q 'realtek,wifi-wfo-radios = <2>;' "$DTS" \
  || { echo "ERROR: 官方 DTS &ni 缺 realtek,wifi-wfo-radios = <2>（NI/WFO 布局不一致 → 有线负载死机）" >&2; exit 1; }
NI_QM="$SRC/target/linux/taurus/files-6.18/drivers/net/ethernet/realtek/rtl9617c/ni/ni_qm.c"
[ -f "$NI_QM" ] || { echo "ERROR: ni_qm.c not found at $NI_QM" >&2; exit 1; }
grep -q 'realtek,wifi-wfo-radios' "$NI_QM" \
  || { echo "ERROR: 上游 ni_qm.c 未使用 DT gate（baseline 早于 342e346caa）" >&2; exit 1; }

# 2e) 温度：0xfffcd120 = -208.6C 会开机即 critical trip 关机；必须是 0xffffd120。
grep -q 'deviation = <0xffffd120>' "$DTS" \
  || { echo "ERROR: 官方 DTS thermal deviation 不是 0xffffd120（boot-shutdown 风险）" >&2; exit 1; }
! grep -q 'deviation = <0xfffcd120>' "$DTS" \
  || { echo "ERROR: 官方 DTS 仍带致命 thermal 值 0xfffcd120" >&2; exit 1; }
# 2f) 网口顺序（网友实机验证）：port@0=lan4 … port@3=lan1，phy-handle 不动，
#     base_mac 跟随 label 反向绑定。
for i in 0 1 2 3; do
  grep -q "port@$i {" "$DTS" || { echo "ERROR: 官方 DTS 缺 port@$i" >&2; exit 1; }
done
for i in 1 2 3 4; do
  grep -q "nvmem-cells = <&base_mac $i>" "$DTS" \
    || { echo "ERROR: 官方 DTS LAN 口缺 base_mac $i 绑定" >&2; exit 1; }
done
grep -q 'label = "lan4"' "$DTS" && grep -q 'label = "lan1"' "$DTS" \
  || { echo "ERROR: 官方 DTS 网口 label 与面板丝印反向绑定丢失" >&2; exit 1; }
# 2g) 面板灯 GPIO（网友实机验证的 4GE R10 定义，gpio_bank0 全组）。
for triple in 'LED_PPP_G 2 GPIO_ACTIVE_LOW' \
              'LED_PWR_G 11 GPIO_ACTIVE_HIGH' \
              'LED_FXS 12 GPIO_ACTIVE_HIGH' \
              'LED_EPHY0 4 GPIO_ACTIVE_LOW' \
              'LED_EPHY1 3 GPIO_ACTIVE_LOW' \
              'LED_EPHY2 1 GPIO_ACTIVE_LOW' \
              'LED_EPHY3 0 GPIO_ACTIVE_LOW' \
              'LED_WPS_G 5 GPIO_ACTIVE_HIGH' \
              'LED_USB0 7 GPIO_ACTIVE_HIGH' \
              'LED_USB1 6 GPIO_ACTIVE_LOW'; do
  lbl=${triple% * *}; rest=${triple#* }; pin=${rest% *}; pol=${rest#* }
  grep -A2 "label = \"$lbl\"" "$DTS" | grep -qE "gpios = <&gpio_bank0 $pin $pol>" \
    || { echo "ERROR: 官方 DTS 灯 $lbl 应为 gpio_bank0 $pin $pol（4GE R10 实机 pin）" >&2; exit 1; }
done
# 电源灯由 DTS default-state = "on" 兜底（替代被删除的 99-pt1570-r10-leds）。
grep -A3 'label = "LED_PWR_G"' "$DTS" | grep -q 'default-state = "on"' \
  || { echo "ERROR: 官方 DTS 电源灯缺 default-state = \"on\"" >&2; exit 1; }
# 2h) USB VBUS：官方 DTS 用 usb-vbus-gpios（驱动 devm_gpiod_get_optional 消费），
#     因此本仓库的 pt1570-usb-vbus init.d 脚本已删除。
grep -q 'usb-vbus-gpios = <&gpio_bank3 4 GPIO_ACTIVE_HIGH>' "$DTS" \
  || { echo "ERROR: 官方 DTS 缺 usb-vbus-gpios（删掉 pt1570-usb-vbus 后 USB 口会没电）" >&2; exit 1; }
# 2i) factory 校准：R10 出厂 0x2000/0x3000 带 TYFC0003 magic。
grep -q 'wifi-calibration@2000' "$DTS" && grep -q 'wifi-calibration@3000' "$DTS" \
  || { echo "ERROR: 官方 DTS 缺 wifi-calibration@2000/@3000" >&2; exit 1; }
[ "$(grep -c 'nvmem-cells = <&wifi_cal_' "$DTS")" -ge 2 ] \
  || { echo "ERROR: 官方 DTS WiFi 节点未绑定校准 nvmem cell" >&2; exit 1; }
echo "  OK   官方 DTS 关键属性齐备（PERST#/rfe/XTAL/WFO/thermal/网口序/灯 GPIO/USB VBUS/校准）"

# --- 2b) 吸收 crysister 的 PON OMCI nvmem 扩展（6 个出厂字符串 cell） ---
# 上游 pon_main.c 只读 pon-serial / base-mac；crysister 的实现额外暴露
# pon-vendor-id / oam-model / equipment-id / hardware-version /
# software-version / omcc-version（运营商下发的 OMCI 身份信息）。
# 只改 DTS 不够 —— 驱动侧必须同步加 sysfs 属性，否则 cell 定义了也没人读。
PON_PATCH="$REPO_ROOT/scripts/patch-pon-omci-nvmem.py"
[ -f "$PON_PATCH" ] || { echo "ERROR: patch-pon-omci-nvmem.py missing: $PON_PATCH" >&2; exit 1; }
python3 "$PON_PATCH" "$SRC" "target/linux/taurus/dts/rtl9617c-pt1570-r10-4ge.dts" \
  || { echo "ERROR: PON OMCI nvmem patch failed" >&2; exit 1; }

# --- 2c) 恢复 2.4G / 5G WiFi 面板灯（DT 驱动的 rtw89 AP LED） ---
# 老版 132 补丁把 AP LED 硬编码为 GPIO8 active-low（LED_WLAN_5G/2G，实机亮过）；
# 新版 130 改成从 wifi 节点的 leds 子节点读 reg/label/active-low，官方 DTS 无此
# 节点 → 灯从未注册。这里给两个 wifi 节点补 leds 子节点（reg=8, active-low,
# default-trigger 绑 phy0radio/phy1radio），并注入 sysfs trigger 兜底脚本。
WLAN_PATCH="$REPO_ROOT/scripts/patch-wifi-led-gpios.py"
[ -f "$WLAN_PATCH" ] || { echo "ERROR: patch-wifi-led-gpios.py missing: $WLAN_PATCH" >&2; exit 1; }
python3 "$WLAN_PATCH" "$SRC" "target/linux/taurus/dts/rtl9617c-pt1570-r10-4ge.dts" \
  || { echo "ERROR: WiFi LED GPIO patch failed" >&2; exit 1; }
mkdir -p "$SRC/files/etc/init.d"
COMMON_WIFI_LED="$REPO_ROOT/scripts/files-common/etc/init.d/pt1570-wifi-leds"
[ -f "$COMMON_WIFI_LED" ] || { echo "ERROR: shared pt1570-wifi-leds asset missing" >&2; exit 1; }
cp -f "$COMMON_WIFI_LED" "$SRC/files/etc/init.d/pt1570-wifi-leds"
chmod 0755 "$SRC/files/etc/init.d/pt1570-wifi-leds"
grep -q 'LED_WLAN_5G' "$DTS" && grep -q 'LED_WLAN_2G' "$DTS" \
  || { echo "ERROR: WiFi LED DTS nodes missing after patch" >&2; exit 1; }
echo "  injected WiFi LED DTS nodes (GPIO8 active-low) + shared pt1570-wifi-leds init"

# --- 2d) 灯键只切灯：共用 lights_toggle 覆盖上游恢复分支 ---
# R10 DTS 的 gpio3:7 = KEY_LIGHTS_TOGGLE -> 事件名 "lights_toggle"；另一键
# gpio3:3 = KEY_RFKILL -> 事件名 "rfkill"，由上游处理器负责 Wi-Fi 开关，
# 本仓库不劫持它、也不注入额外 WPS 处理器。H10-CU 的 wlan 键也软链到同一个
# 上游 rfkill，保证两板 WiFi 键行为一致。
RFKILL="$SRC/target/linux/taurus/base-files/etc/rc.button/rfkill"
[ -f "$RFKILL" ] || { echo "ERROR: 上游 rfkill 处理器缺失：$RFKILL" >&2; exit 1; }
grep -q 'wifi_rfkill_set' "$RFKILL" && grep -q 'wifi reload' "$RFKILL" \
  || { echo "ERROR: 上游 rfkill 处理器不是 WiFi 开关实现" >&2; exit 1; }
COMMON_BTN="$REPO_ROOT/scripts/files-common/etc/rc.button"
mkdir -p "$SRC/files/etc/rc.button"
[ -f "$COMMON_BTN/lights_toggle" ] \
  || { echo "ERROR: shared lights_toggle asset missing" >&2; exit 1; }
cp -f "$COMMON_BTN/lights_toggle" "$SRC/files/etc/rc.button/lights_toggle"
chmod 0755 "$SRC/files/etc/rc.button/lights_toggle"
grep -q 'pt1570-wifi-leds apply' "$SRC/files/etc/rc.button/lights_toggle" \
  || { echo "ERROR: lights_toggle recovery injection failed" >&2; exit 1; }
grep -q 'uptime_cs' "$SRC/files/etc/rc.button/lights_toggle" \
  && grep -q 'rtl9617c_lights_toggle.ts' "$SRC/files/etc/rc.button/lights_toggle" \
  || { echo "ERROR: lights_toggle upstream debounce missing" >&2; exit 1; }
! grep -q '/etc/rc.wps' "$SRC/files/etc/rc.button/lights_toggle" \
  || { echo "ERROR: LED button handler must not invoke WPS" >&2; exit 1; }
echo "  injected shared rc.button/lights_toggle (LED only; upstream rfkill untouched)"

# --- 3) profile 包卫生 ---
# 3a) tc / mtr / conntrack-tools：当前 OpenWrt packages feed 不提供，upstream
#     Device/... 仍列着，保留会导致包闭包与镜像组装不一致（run106 已验证剥离可行）。
# 3b) wpad-mbedtls：官方 profile 显式列 wpad-mbedtls，而本仓库 Config.txt 固定
#     wpad-openssl；wpad-* 互相 PROVIDES/CONFLICTS，同时入选会让镜像组装冲突。
#     保留已实机验证的 wpad-openssl，剥离 mbedtls 变体（Config.txt 仍负责选包）。
sed -i -E 's/(^|[[:space:]])(tc|mtr|conntrack-tools|wpad-mbedtls)([[:space:]]|$)/ /g' "$IMG_DIR/Makefile"
! grep -qE '[[:space:]](tc|mtr|conntrack-tools|wpad-mbedtls)([[:space:]]|$)' "$IMG_DIR/Makefile" \
  || { echo "ERROR: profile 包卫生失败（tc/mtr/conntrack-tools/wpad-mbedtls 仍在）" >&2; exit 1; }
grep -q 'kmod-rtl9617c-wfo' "$IMG_DIR/Makefile" \
  || { echo "ERROR: 官方 profile 丢 kmod-rtl9617c-wfo（WFO 硬件卸载没了）" >&2; exit 1; }
grep -q 'kmod-rtw89-8852ce' "$IMG_DIR/Makefile" && grep -q 'kmod-rtw89-8192xbe' "$IMG_DIR/Makefile" \
  || { echo "ERROR: 官方 profile 缺 rtw89 双卡 kmod" >&2; exit 1; }
echo "  OK   profile 包卫生：剥离 tc/mtr/conntrack-tools/wpad-mbedtls，保留 wpad-openssl 基线"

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

# --- 6) 共享 140 iFEM TX power 补丁（个性化保留项，绝对不能删） ---
# 上游 131 自 70a945a997 起把 AP 固件 limit 表清位收进 rtw89_chip_set_txpwr()；
# 但 iFEM（rfe-type 50）能力上游未吸收（133 已删），只能靠本补丁维持。
TXPWR_FIX="$ASSETS/../../scripts/patches-shared/140-wifi-rtw89-8192xb-ifem-txpwr-limit.patch"
[ -f "$TXPWR_FIX" ] || { echo "ERROR: shared 140 txpwr patch missing: $TXPWR_FIX" >&2; exit 1; }
[ -d "$RTL_DIR" ] || { echo "ERROR: $RTL_DIR missing (baseline too old)" >&2; exit 1; }
[ -f "$RTL_DIR/131-wifi-rtw89-ap-ra-and-txpwr.patch" ] \
  || { echo "ERROR: upstream patch 131 missing; 140 would not apply" >&2; exit 1; }
grep -q 'rtw89_ap_fw_use_byr_txpwr' "$RTL_DIR/131-wifi-rtw89-ap-ra-and-txpwr.patch" \
  || { echo "ERROR: upstream 131 predates 70a945a; shared 140 needs rtw89_ap_fw_use_byr_txpwr()" >&2; exit 1; }
cp -f "$TXPWR_FIX" "$RTL_DIR/140-wifi-rtw89-8192xb-ifem-txpwr-limit.patch"
grep -q 'rtw89_is_8192xb_ifem' "$RTL_DIR/140-wifi-rtw89-8192xb-ifem-txpwr-limit.patch" \
  || { echo "ERROR: 140 txpwr fix patch copy failed" >&2; exit 1; }
echo "  injected shared 140-wifi-rtw89-8192xb-ifem-txpwr-limit.patch (iFEM 20 dBm 封顶)"

# --- 7) 迁移后残留检查：exp 变体不得再出现在源码树里 ---
[ ! -f "$DTS_DIR/rtl9617c-pt1570-r10-rtw89.dts" ] \
  || { echo "ERROR: exp DTS 仍被注入（应已彻底移除）" >&2; exit 1; }
! grep -q 'youhua_pt1570_r10_rtw89_exp' "$IMG_DIR/Makefile" \
  || { echo "ERROR: exp profile 仍在 image/Makefile" >&2; exit 1; }
! grep -q 'youhua,pt1570-r10-rtw89-exp' "$PLAT" \
  || { echo "ERROR: exp board 仍在 platform.sh 白名单" >&2; exit 1; }
[ ! -f "$SRC/files/etc/uci-defaults/99-pt1570-r10-leds" ] \
  || { echo "ERROR: 99-pt1570-r10-leds 不应再进镜像（官方 01_leds + DTS 已覆盖）" >&2; exit 1; }
[ ! -f "$SRC/files/etc/init.d/pt1570-usb-vbus" ] \
  || { echo "ERROR: pt1570-usb-vbus 不应再进镜像（官方 DTS usb-vbus-gpios 已覆盖）" >&2; exit 1; }
echo "  all injections verified (upstream official board + 3 项个性化资产)"
