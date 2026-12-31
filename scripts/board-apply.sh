#!/bin/bash
# 两机型共用板级注入与硬断言（参数由 scripts/board-variants.sh 驱动）。
# 合并原 boards/pt1570-r10 与 boards/pt1570-h10-cu 的 apply.sh：公共断言只写一份，
# 两板差异集中在各自的 case 分支里，避免上游一改就要多处同步。
#
# 流程：
#   0) 基线标记（refactor 树 + rtw89-ap-firmware）
#   1) 上游官方板级资产齐备（DTS / profile / platform.sh / board.d）
#   2) 官方 DTS 关键属性硬断言 + 板级专属硬件断言
#   3) profile 包卫生（剥离 wpad-mbedtls）
#   4) 注入个性化资产：3 把 apk 公钥、wireless（模板渲染）
#   5) 迁移后残留检查（旧 exp 变体不得再出现）
set -e

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=board-variants.sh
source "$REPO_ROOT/scripts/board-variants.sh"
board_load "${BOARD:?BOARD required (board-variants.sh)}"
SRC="$(pwd)"

DTS_DIR="$SRC/target/linux/taurus/dts"
IMG_DIR="$SRC/target/linux/taurus/image"
PLAT="$SRC/target/linux/taurus/base-files/lib/upgrade/platform.sh"
BOARD_D="$SRC/target/linux/taurus/base-files/etc/board.d"
RTL_DIR="$SRC/package/kernel/mac80211/patches/rtl"
DTS="$DTS_DIR/$BOARD_DTS.dts"

fail() { echo "ERROR: $*" >&2; exit 1; }
have() { [ -f "$1" ] || fail "$2"; }
has() {
  local pat="$1" file="$2" msg="$3"
  grep -q -- "$pat" "$file" || fail "$msg"
}
hasF() {
  local pat="$1" file="$2" msg="$3"
  grep -qF -- "$pat" "$file" || fail "$msg"
}
# node_has <anchor> <pattern> <message>：在 $DT_ALL 中以 anchor 开头的节点内找 pattern
node_has() {
  local anchor="$1" pat="$2" msg="$3"
  awk -v t="$anchor" -v p="$pat" '
    index($0, t) {f=1}
    f && index($0, p) {ok=1; exit}
    f && /^};/ {exit}
    END {exit ok?0:1}
  ' "$DT_ALL" || fail "$msg"
}
pick_patch() {
  local n
  for n in "$@"; do
    [ -f "$RTL_DIR/$n" ] && { printf '%s' "$RTL_DIR/$n"; return 0; }
  done
  return 1
}

echo "=== board-apply.sh ($BOARD / upstream official board) ==="
echo "assets=$REPO_ROOT/scripts src=$SRC"

# --- 0) 基线标记：必须是带 pcie0_port 的 refactor 树 ---
have "$DTS_DIR/rtk-taurus.dtsi" "rtk-taurus.dtsi missing (not refactor baseline)"
has 'pcie0_port:' "$DTS_DIR/rtk-taurus.dtsi" "pcie0_port missing (baseline older than 2df200550b73)"
have "$SRC/package/firmware/rtw89-ap-firmware/Makefile" \
  "rtw89-ap-firmware package missing (baseline older than 299da19e2ea6)"

# 上游把 H10 硬件定义拆到共享 dtsi；拼成临时单一视图供断言使用（不落源码树）。
DT_ALL=""
if [ -n "${BOARD_DTSI:-}" ]; then
  have "$DTS_DIR/$BOARD_DTSI" "$BOARD_DTSI missing（source predates DTS split）"
  DT_ALL="$(mktemp "${TMPDIR:-/tmp}/pt1570-dt-XXXXXX")"
  trap 'rm -f "$DT_ALL"' EXIT
  cat "$DTS" "$DTS_DIR/$BOARD_DTSI" > "$DT_ALL"
else
  DT_ALL="$DTS"
fi

case "$BOARD" in
  pt1570-r10)
    DEVICE_DTS_EXPECT='rtl9617c-pt1570-r10-4ge'
    ;;
  pt1570-h10-cu)
    DEVICE_DTS_EXPECT='rtl9617c-pt1570-h10-cu'
    ;;
  *)
    fail "board-apply.sh 缺少 $BOARD 的板级分支"
    ;;
esac

# --- 1) 上游官方板级资产必须齐备（本仓库不再注入任何一项） ---
have "$DTS" "上游官方 DTS 缺失 $DTS（source 早于 $BOARD 官方支持）"
has "compatible = \"$BOARD_COMPAT\"" "$DTS" "官方 DTS 根 compatible 首项不是 $BOARD_COMPAT"
has "define Device/$BOARD_PROFILE" "$IMG_DIR/Makefile" "上游 image/Makefile 缺 profile $BOARD_PROFILE"
has "DEVICE_DTS := $DEVICE_DTS_EXPECT" "$IMG_DIR/Makefile" \
  "上游 profile 未指向 $DEVICE_DTS_EXPECT"
[ "$(grep -c "$BOARD_COMPAT" "$PLAT")" -ge 2 ] \
  || fail "platform.sh 未在 check_image/do_upgrade 两个 case 里放行 $BOARD_COMPAT"
has "$BOARD_COMPAT" "$BOARD_D/02_network" \
  "board.d/02_network 未注册 $BOARD_COMPAT（首启无 LAN/WAN）"
has "$BOARD_COMPAT" "$BOARD_D/01_leds" \
  "board.d/01_leds 未注册 $BOARD_COMPAT（面板灯无 netdev trigger）"

if [ "$BOARD" = 'pt1570-r10' ]; then
  # 官方 01_leds 的 R10 灯序必须与网友实机验证一致：MAC port 与面板丝印相反，
  # 所以 lan1->LED_EPHY3 … lan4->LED_EPHY0（与被删除的 99-pt1570-r10-leds 等价）。
  for pair in 'lan1" "LAN1" "LED_EPHY3' 'lan2" "LAN2" "LED_EPHY2' \
              'lan3" "LAN3" "LED_EPHY1' 'lan4" "LAN4" "LED_EPHY0'; do
    hasF "$pair" "$BOARD_D/01_leds" "官方 01_leds 缺 R10 反向灯序绑定（$pair）"
  done
else
  # 2026-12-03 upstream refactor renamed the rtw89 patches:
  #   100->104 ap-firmware-variant, 101->105 factory-calibration,
  #   102->111 8852c-ap-firmware-support, 103->121 add-8192xbe.
  # Accept either naming so both rolling HEAD and pinned older SHAs build.
  pick_patch 104-wifi-rtw89-ap-firmware-variant.patch 100-wifi-rtw89-ap-firmware-variant.patch \
    >/dev/null || fail "rtw89 AP firmware variant patch missing (baseline too old)"
  pick_patch 121-wifi-rtw89-add-8192xbe.patch 103-wifi-rtw89-add-8192xbe.patch \
    >/dev/null || fail "rtw89 8192XB backports patch missing (baseline too old)"
  if [ -f "$RTL_DIR/132-wifi-rtw89-rtl9617c-wfo.patch" ]; then
    echo "  detected rtw89 WFO patch 132 (RX-path fixes)"
  fi
fi
echo "  OK   上游官方 DTS / profile / platform.sh / board.d 覆盖 $BOARD_COMPAT"

# --- 2) 官方 DTS 关键属性硬断言（两板共用；等价于旧 exp DTS 的全部守卫） ---
# 2a) PCIe PERST#：缺了网卡永远停在 reset（POLL_COMPLIANCE，iw dev 空）。
has 'reset-gpios = <&gpio_bank3 5 GPIO_ACTIVE_LOW>' "$DT_ALL" \
  "官方 DTS 缺 &pcie0 reset-gpios（5G PERST#）"
has 'reset-gpios = <&gpio_bank3 6 GPIO_ACTIVE_LOW>' "$DT_ALL" \
  "官方 DTS 缺 &pcie1 reset-gpios（2.4G PERST#）"
has 'irq-affinity = <1>' "$DT_ALL" && has 'irq-affinity = <2>' "$DT_ALL" \
  || fail "官方 DTS 缺 PCIe IRQ affinity"
# 2b) WiFi 前端：2.4G 无外置 FEM → iFEM rfe 50；5G 保持 RFE54。
node_has '&pcie0_port' 'realtek,rfe-type = <54>' "官方 DTS 5G 节点必须 rfe-type = <54>"
node_has '&pcie1_port' 'realtek,rfe-type = <50>' "官方 DTS 2.4G 节点必须 rfe-type = <50>（iFEM，无外置 FEM）"
# 2c) XTAL 冷启动保留（上游把 113/123 折进 111/121，改 DTB 属性）。
node_has '&pcie0_port' 'realtek,preserve-xtal-si-ctrl' \
  "官方 DTS 5G 节点缺 realtek,preserve-xtal-si-ctrl（冷启动晶振被清）"
node_has '&pcie1_port' 'realtek,preserve-xtal-trim' \
  "官方 DTS 2.4G 节点缺 realtek,preserve-xtal-trim"
has 'realtek,ap-firmware' "$DT_ALL" "官方 DTS 缺 realtek,ap-firmware"
for pair in \
  "111-wifi-rtw89-8852c-ap-firmware-support.patch:102-wifi-rtw89-8852c-ap-firmware-support.patch:realtek,preserve-xtal-si-ctrl" \
  "121-wifi-rtw89-add-8192xbe.patch:103-wifi-rtw89-add-8192xbe.patch:realtek,preserve-xtal-trim"; do
  p111=${pair%%:*}; rest=${pair#*:}; p102=${rest%%:*}; prop=${rest#*:}
  pf=$(pick_patch "$p111" "$p102") || fail "上游补丁 $p111 缺失"
  has "$prop" "$pf" "上游 ${pf##*/} 丢了 DTB XTAL gate '$prop'"
done
# 2d) WFO：PE ATU 窗口必须从 Linux 内存隔离；NI 缓冲池布局走 DT 属性 gate。
#     旧上游：单个 pe-atu-shadow@fc00000 节点带 6 组 reg；
#     新上游（Linux 6.13+/7.x reserved_mem 只认首个 reg）：拆成 6 个单 reg 的
#     pe-atu-* no-map 子节点。两种形态都要完整覆盖 6 个 ATU 窗口。
if grep -q 'pe-atu-shadow@fc00000' "$DT_ALL"; then
  has '0x1fc00000' "$DT_ALL" "官方 DTS 缺 pe-atu-shadow no-map（WFO ATU 窗口会踩 Linux 内存）"
  has 'no-map;' "$DT_ALL" "官方 DTS 缺 pe-atu-shadow no-map（WFO ATU 窗口会踩 Linux 内存）"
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
      || fail "官方 DTS 缺 $node no-map（WFO ATU 窗口会踩 Linux 内存）"
  done
fi
has 'realtek,wifi-wfo-radios = <2>;' "$DT_ALL" \
  "官方 DTS &ni 缺 realtek,wifi-wfo-radios = <2>（NI/WFO 布局不一致 → 有线负载死机）"
NI_QM="$SRC/target/linux/taurus/files-6.18/drivers/net/ethernet/realtek/rtl9617c/ni/ni_qm.c"
have "$NI_QM" "ni_qm.c not found at $NI_QM"
has 'realtek,wifi-wfo-radios' "$NI_QM" \
  "上游 ni_qm.c 未使用 DT gate（baseline 早于 342e346caa）"
# 2e) factory 校准：出厂 0x2000/0x3000 带校准 magic。
has 'wifi-calibration@2000' "$DT_ALL" "官方 DTS 缺 wifi-calibration@2000/@3000"
has 'wifi-calibration@3000' "$DT_ALL" "官方 DTS 缺 wifi-calibration@2000/@3000"
[ "$(grep -c 'nvmem-cells = <&wifi_cal_' "$DT_ALL")" -ge 2 ] \
  || fail "官方 DTS WiFi 节点未绑定校准 nvmem cell"

if [ "$BOARD" = 'pt1570-r10' ]; then
  # 2f) 温度：0xfffcd120 = -208.6C 会开机即 critical trip 关机；必须是 0xffffd120。
  has 'deviation = <0xffffd120>' "$DTS" "官方 DTS thermal deviation 不是 0xffffd120（boot-shutdown 风险）"
  ! grep -q 'deviation = <0xfffcd120>' "$DTS" || fail "官方 DTS 仍带致命 thermal 值 0xfffcd120"
  # 2g) 网口顺序（网友实机验证）：port@0=lan4 … port@3=lan1，phy-handle 不动，
  #     base_mac 跟随 label 反向绑定。
  for i in 0 1 2 3; do
    has "port@$i {" "$DTS" "官方 DTS 缺 port@$i"
  done
  for i in 1 2 3 4; do
    has "nvmem-cells = <&base_mac $i>" "$DTS" "官方 DTS LAN 口缺 base_mac $i 绑定"
  done
  has 'label = "lan4"' "$DTS" "官方 DTS 网口 label 与面板丝印反向绑定丢失"
  has 'label = "lan1"' "$DTS" "官方 DTS 网口 label 与面板丝印反向绑定丢失"
  # 2h) 面板灯 GPIO（网友实机验证的 4GE R10 定义，gpio_bank0 全组）。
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
      || fail "官方 DTS 灯 $lbl 应为 gpio_bank0 $pin $pol（4GE R10 实机 pin）"
  done
  # 电源灯由 DTS default-state = "on" 兜底（替代被删除的 99-pt1570-r10-leds）。
  grep -A3 'label = "LED_PWR_G"' "$DTS" | grep -q 'default-state = "on"' \
    || fail "官方 DTS 电源灯缺 default-state = \"on\""
  # 2i) USB VBUS：官方 DTS 用 usb-vbus-gpios（驱动 devm_gpiod_get_optional 消费），
  #     因此本仓库的 pt1570-usb-vbus init.d 脚本已删除。
  has 'usb-vbus-gpios = <&gpio_bank3 4 GPIO_ACTIVE_HIGH>' "$DTS" \
    "官方 DTS 缺 usb-vbus-gpios（删掉 pt1570-usb-vbus 后 USB 口会没电）"
  echo "  OK   官方 DTS 关键属性齐备（PERST#/rfe/XTAL/WFO/thermal/网口序/灯 GPIO/USB VBUS/校准）"
else
  # 2e) 2.5G 口：外置 RTL8221B，HisGMII + serdes-option-mode=1，netdev 名 lan1。
  has 'realtek,hisgmii' "$DT_ALL" "官方 DTS 缺 2.5G PHY HisGMII/serdes-option-mode"
  has 'realtek,serdes-option-mode = <1>' "$DT_ALL" "官方 DTS 缺 2.5G PHY HisGMII/serdes-option-mode"
  has 'phy-mode = "2500base-x"' "$DT_ALL" "官方 DTS 缺 port@6 2500base-x（2.5G 口）"
  # 2f) 面板灯：上游 PR#25（3208b1c）已把 LED_EPHY0 扶正为 2.5G 面板灯
  #     （gpio_bank0 4 ACTIVE_LOW，01_leds 绑 lan1）；RJ45 口内灯仍由 RTL8221B
  #     PHY LED engine 驱动（上游）。两者是不同物理灯，
  #     面板灯 = GPIO EPHY0，jack lamp = PHY engine，不冲突。
  has 'label = "LED_EPHY0"' "$DT_ALL" "官方 DTS 缺 2.5G 面板灯 LED_EPHY0（bank0 4 ACTIVE_LOW）"
  has 'gpios = <&gpio_bank0 4 GPIO_ACTIVE_LOW>' "$DT_ALL" \
    "官方 DTS 缺 2.5G 面板灯 LED_EPHY0（bank0 4 ACTIVE_LOW）"
  # 2g) 温度：0xfffcd120 会开机即 critical trip 关机，绝不能出现。
  ! grep -q 'deviation = <0xfffcd120>' "$DTS" || fail "官方 DTS 带致命 thermal 值 0xfffcd120"
  has 'deviation = <' "$DTS" "官方 DTS 未设置 thermal deviation"
  echo "  INFO thermal deviation = $(grep -o 'deviation = <[^>]*>' "$DTS" | head -1)（官方值；exp 变体曾用 0xffffd120，刷机后请实测温度读数）"
  # 2h) 2.4G / 5G WiFi 面板灯：上游 3208b1c+ 已把 LED 节点移到板级 cu.dts。
  #     本仓库不再往共享 dtsi 插节点，否则 cu.dts include dtsi 后会出现同名
  #     label 双重定义。这里只做硬断言，不注入任何运行时灯脚本。
  for led in LED_WLAN_5G LED_WLAN_2G; do
    has "label = \"$led\"" "$DTS" "官方 cu.dts 缺 WiFi LED $led（上游基线过旧？）"
  done
  ! grep -q 'LED_WLAN_5G' "$DTS_DIR/$BOARD_DTSI" \
    || fail "共享 dtsi 仍含 LED_WLAN_*，会与 cu.dts 双重定义"
  # 2i) 物理按键：上游 7b7d607f 已修正键码，纯断言。
  #     cu.dts 的 &pt1570_keys 已是 KEY_LIGHTS_TOGGLE(gpio3:7,100ms) + KEY_RFKILL(gpio3:3,100ms)。
  has 'linux,code = <KEY_LIGHTS_TOGGLE>;' "$DTS" "上游 cu.dts 键码未与 R10 对齐"
  has 'linux,code = <KEY_RFKILL>;' "$DTS" "上游 cu.dts 键码未与 R10 对齐"
  ! grep -q 'KEY_WPS_BUTTON\|KEY_WLAN' "$DTS" || fail "上游 cu.dts 仍有 WPS/WLAN 错误键码"
  echo "  verified upstream WiFi LED nodes in cu.dts"
  echo "  OK   H10-CU 键码上游已修正 (指示灯/无线, same as R10)"
  echo "  OK   官方 DTS 关键属性齐备（PERST#/rfe/XTAL/WFO/2.5G/灯/thermal/校准）"
fi

# --- 2j) 按键：保留上游 rfkill 处理器（Wi-Fi 开关） ---
RFKILL="$SRC/target/linux/taurus/base-files/etc/rc.button/rfkill"
have "$RFKILL" "上游 rfkill 处理器缺失：$RFKILL"
has 'wifi_rfkill_set' "$RFKILL" "上游 rfkill 处理器不是 WiFi 开关实现"
has 'wifi reload' "$RFKILL" "上游 rfkill 处理器不是 WiFi 开关实现"

# --- 3) profile 包卫生 ---
# wpad-mbedtls：官方 profile 显式列 wpad-mbedtls，而本仓库 Config 固定
# wpad-openssl；wpad-* 互相 PROVIDES/CONFLICTS，同时入选会让镜像组装冲突。
sed -i -E 's/(^|[[:space:]])(wpad-mbedtls)([[:space:]]|$)/ /g' "$IMG_DIR/Makefile"
! grep -qE '[[:space:]]wpad-mbedtls([[:space:]]|$)' "$IMG_DIR/Makefile" \
  || fail "profile 包卫生失败（wpad-mbedtls 仍在）"
has 'kmod-rtl9617c-wfo' "$IMG_DIR/Makefile" "官方 profile 丢 kmod-rtl9617c-wfo（WFO 硬件卸载没了）"
has 'kmod-rtw89-8852ce' "$IMG_DIR/Makefile" "官方 profile 缺 rtw89 双卡 kmod"
has 'kmod-rtw89-8192xbe' "$IMG_DIR/Makefile" "官方 profile 缺 rtw89 双卡 kmod"
echo "  OK   profile 包卫生：剥离 wpad-mbedtls，保留 wpad-openssl 基线"

# --- 4) apk repository signing keys（个性化保留项） ---
KEYS_SRC="$REPO_ROOT/scripts/apk-keys"
KEYS_DST="$SRC/files/etc/apk/keys"
mkdir -p "$KEYS_DST"
cp -f "$KEYS_SRC"/*.pem "$KEYS_DST"/
for k in openwrt-snapshots.pem immortalwrt-25.12.pem openwrt-25.12.pem; do
  [ -s "$KEYS_DST/$k" ] || fail "apk key $k not injected"
done
echo "  injected 3 apk keys (openwrt-snapshots + immortalwrt-25.12 + openwrt-25.12)"

# --- 5) 预置 wireless overlay（模板渲染，个性化保留项） ---
TPL="$REPO_ROOT/scripts/wireless.tpl"
have "$TPL" "缺少无线模板 scripts/wireless.tpl"
mkdir -p "$SRC/files/etc/config"
sed "s|@WIFI_TAG@|$BOARD_WIFI_TAG|g" "$TPL" > "$SRC/files/etc/config/wireless"
has "path 'soc/f4325000.pcie" "$SRC/files/etc/config/wireless" "wireless overlay injection failed"
echo "  injected wireless overlay (PT1570-$BOARD_WIFI_TAG-5G / -2.4G)"

# --- 6) 迁移后残留检查：旧 exp 变体不得再出现在源码树里 ---
if [ "$BOARD" = 'pt1570-r10' ]; then
  EXP_DTS='rtl9617c-pt1570-r10-rtw89.dts'
  EXP_PROFILE='youhua_pt1570_r10_rtw89_exp'
  EXP_BOARD='youhua,pt1570-r10-rtw89-exp'
  [ ! -f "$DTS_DIR/$EXP_DTS" ] || fail "exp DTS 仍被注入（应已彻底移除）"
  [ ! -f "$SRC/files/etc/uci-defaults/99-pt1570-r10-leds" ] \
    || fail "99-pt1570-r10-leds 不应再进镜像（官方 01_leds + DTS 已覆盖）"
  [ ! -f "$SRC/files/etc/init.d/pt1570-usb-vbus" ] \
    || fail "pt1570-usb-vbus 不应再进镜像（官方 DTS usb-vbus-gpios 已覆盖）"
else
  EXP_DTS='rtl9617c-pt1570-h10-cu-rtw89.dts'
  EXP_PROFILE='youhua_pt1570_h10_cu_rtw89_exp'
  EXP_BOARD='youhua,pt1570-h10-cu-rtw89-exp'
  [ ! -f "$DTS_DIR/$EXP_DTS" ] || fail "exp DTS 仍被注入（应已彻底移除）"
  ! grep -q "$EXP_BOARD" "$BOARD_D/01_leds" || fail "exp board 仍在 board.d/01_leds"
fi
! grep -q "$EXP_PROFILE" "$IMG_DIR/Makefile" || fail "exp profile 仍在 image/Makefile"
! grep -q "$EXP_BOARD" "$PLAT" || fail "exp board 仍在 platform.sh 白名单"
echo "  all injections verified (upstream official board + 2 项个性化资产)"
