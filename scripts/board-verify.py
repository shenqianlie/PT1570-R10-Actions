#!/usr/bin/env python3
"""Static assertions for PT1570 firmware builds (upstream official boards).

合并原 boards/pt1570-r10/scripts/verify.py 与 boards/pt1570-h10-cu/scripts/verify.py：
公共断言只写一份，板级差异按 BOARD 分支；板型参数来自 scripts/board-variants.sh
（由 scripts/board-verify.sh 导出）。
用法：cd <源码树> && BOARD=<board> SRC_DIR=. bash scripts/board-verify.sh
"""
import os
import pathlib
import sys

SRC = pathlib.Path(os.environ.get("SRC_DIR", "."))
ROOT = pathlib.Path(os.environ.get("REPO_ROOT") or os.environ.get(
    "GITHUB_WORKSPACE", pathlib.Path(__file__).resolve().parents[1]))

BOARD = os.environ.get("BOARD", "")
DTS_NAME = os.environ.get("BOARD_DTS", "")
COMPAT = os.environ.get("BOARD_COMPAT", "")
PROFILE = os.environ.get("BOARD_PROFILE", "")
DTSI_NAME = os.environ.get("BOARD_DTSI", "")
WIFI_TAG = os.environ.get("BOARD_WIFI_TAG", "")
DTS_REL = "target/linux/taurus/dts/%s.dts" % DTS_NAME

if not (BOARD and DTS_NAME and COMPAT and PROFILE and WIFI_TAG):
    sys.exit("ERROR: BOARD/BOARD_DTS/BOARD_COMPAT/BOARD_PROFILE/BOARD_WIFI_TAG "
             "must be exported (use scripts/board-verify.sh)")

errors = []


def check(cond, msg):
    if cond:
        print("  OK   " + msg)
    else:
        errors.append(msg)
        print("  FAIL " + msg, file=sys.stderr)


def read(path):
    try:
        return pathlib.Path(path).read_text(encoding="utf-8", errors="ignore")
    except Exception:
        return ""


def node_block(text, head):
    i = text.find(head)
    if i < 0:
        return ""
    j = text.find("\n};", i)
    return text[i:j] if j > 0 else text[i:]


cfg = read(SRC / "target/linux/taurus/config-6.18")
dtsi = read(SRC / "target/linux/taurus/dts/rtk-taurus.dtsi")
dts = read(SRC / DTS_REL)   # 板级壳（H10 为 cu.dts，多数硬件属性在共享 dtsi）
shared_dtsi = read(SRC / "target/linux/taurus/dts" / DTSI_NAME) if DTSI_NAME else ""
hw = dts + "\n" + shared_dtsi if DTSI_NAME else dts
mk = read(SRC / "target/linux/taurus/image/Makefile")
plat = read(SRC / "target/linux/taurus/base-files/lib/upgrade/platform.sh")
board_net = read(SRC / "target/linux/taurus/base-files/etc/board.d/02_network")
board_leds = read(SRC / "target/linux/taurus/base-files/etc/board.d/01_leds")
dotconfig = read(SRC / ".config")
feeds = read(SRC / "feeds.conf.default")
realtek_mk = read(SRC / "package/kernel/mac80211/realtek.mk")
ni_qm = read(SRC / "target/linux/taurus/files-6.18/drivers/net/ethernet/"
             "realtek/rtl9617c/ni/ni_qm.c")
wireless_tpl = read(ROOT / "scripts/wireless.tpl")
wireless = wireless_tpl.replace("@WIFI_TAG@", WIFI_TAG)
injected_wireless = read(SRC / "files/etc/config/wireless")

print("=== board-verify.py (%s / upstream official board) ===" % BOARD)

# 1) 上游官方板级资产齐备（本仓库不再注入 DTS / profile / 白名单 / board.d）。
check(dts != "", "上游官方 DTS 存在: " + DTS_REL)
if DTSI_NAME:
    check(shared_dtsi != "", "上游共享 dtsi 存在: target/linux/taurus/dts/" + DTSI_NAME)
check('compatible = "%s"' % COMPAT in dts, "官方 DTS 根 compatible 首项 = " + COMPAT)
check("define Device/%s" % PROFILE in mk, "上游 image/Makefile 含 profile " + PROFILE)
check("DEVICE_DTS := %s" % DTS_NAME in mk, "profile 指向官方 DTS")
check(plat.count(COMPAT) >= 2, "platform.sh 两个 case 都放行 " + COMPAT)
check(COMPAT in board_net, "board.d/02_network 已注册 " + COMPAT)
check(COMPAT in board_leds, "board.d/01_leds 已注册 " + COMPAT)

# 2) rtw89 上游布局：AP firmware 包 + mac80211 补丁（新旧命名都接受）。
check((SRC / "package/firmware/rtw89-ap-firmware/Makefile").is_file(),
      "upstream rtw89-ap-firmware package present")
for names in [
    ("104-wifi-rtw89-ap-firmware-variant.patch", "100-wifi-rtw89-ap-firmware-variant.patch"),
    ("105-wifi-rtw89-factory-calibration.patch", "101-wifi-rtw89-factory-calibration.patch"),
    ("111-wifi-rtw89-8852c-ap-firmware-support.patch", "102-wifi-rtw89-8852c-ap-firmware-support.patch"),
    ("121-wifi-rtw89-add-8192xbe.patch", "103-wifi-rtw89-add-8192xbe.patch"),
]:
    check(any((SRC / "package/kernel/mac80211/patches/rtl" / n).is_file() for n in names),
          "mac80211 rtw89 patch present: " + "/".join(names))
wfo = SRC / "package/kernel/mac80211/patches/rtl/132-wifi-rtw89-rtl9617c-wfo.patch"
if wfo.is_file():
    print("  INFO rtw89 WFO RX-path fixes present (2026-12-03 refactor)")
check("KernelPackage/rtw89-8192xbe" in realtek_mk,
      "realtek.mk has rtw89-8192xbe kernel package")
if BOARD == "pt1570-r10":
    check("CONFIG_RTW89_8192XBE=y" not in cfg,
          "old built-in CONFIG_RTW89_8192XBE removed from target config")
else:
    check("CONFIG_RTW89_8192XBE=y" not in cfg
          and "CONFIG_RTW89_8852CE=y" not in cfg,
          "old built-in CONFIG_RTW89_* removed from target config")

pcie0 = node_block(hw, "&pcie0_port")
pcie1 = node_block(hw, "&pcie1_port")

# 3) 关键硬件属性（等价于旧 exp DTS 的全部守卫）。
check("reset-gpios = <&gpio_bank3 5 GPIO_ACTIVE_LOW>" in hw,
      "官方 DTS &pcie0 reset-gpios bank3 pin5 (5G PERST#)")
check("reset-gpios = <&gpio_bank3 6 GPIO_ACTIVE_LOW>" in hw,
      "官方 DTS &pcie1 reset-gpios bank3 pin6 (2.4G PERST#)")
check("irq-affinity = <1>" in hw and "irq-affinity = <2>" in hw,
      "官方 DTS PCIe IRQ affinity pinned for both radios")
check("pcie0_port:" in dtsi and "pcie1_port:" in dtsi,
      "DTSI exposes pcie0_port/pcie1_port")
check("pci10ec,c852" in pcie0 and "realtek,ap-firmware" in pcie0,
      "5G 节点 = pci10ec,c852 + AP firmware")
check("pci10ec,0192" in pcie1, "2.4G 节点 = pci10ec,0192")
check("realtek,rfe-type = <54>" in pcie0, "5G rfe-type = <54>")
check("realtek,rfe-type = <50>" in pcie1,
      "2.4G rfe-type = <50>（iFEM，无外置 FEM）")
check("realtek,preserve-xtal-si-ctrl" in pcie0,
      "5G 节点声明 preserve-xtal-si-ctrl（冷启动 XTAL 保留）")
check("realtek,preserve-xtal-trim" in pcie1,
      "2.4G 节点声明 preserve-xtal-trim")
for xtal_patch, gate in [
    ("111-wifi-rtw89-8852c-ap-firmware-support.patch", "realtek,preserve-xtal-si-ctrl"),
    ("121-wifi-rtw89-add-8192xbe.patch", "realtek,preserve-xtal-trim"),
]:
    xp = read(SRC / "package/kernel/mac80211/patches/rtl" / xtal_patch)
    check(gate in xp and "of_property_read_bool" in xp,
          "upstream %s carries DTB XTAL gate '%s'" % (xtal_patch, gate))

# 4) WFO / PE：ATU 窗口隔离 + NI 缓冲池布局 DT gate。
# 旧上游：单个 pe-atu-shadow@fc00000 带 6 组 reg；
# 新上游（Linux 6.13+/7.x reserved_mem 只认首个 reg）：6 个单 reg pe-atu-* 子节点。
PE_ATU_NODES = (
    ("pe-atu-imem@fc00000", "0x0fc00000"),
    ("pe-atu-ni@10000000", "0x10000000"),
    ("pe-atu-radio0@11000000", "0x11000000"),
    ("pe-atu-radio1@12000000", "0x12000000"),
    ("pe-atu-dmalso@13000000", "0x13000000"),
    ("pe-atu-boot@1fc00000", "0x1fc00000"),
)
if "pe-atu-shadow@fc00000" in hw:
    check("0x0fc00000" in hw and "0x1fc00000" in hw and "no-map;" in hw,
          "官方 DTS reserved-memory 有 pe-atu-shadow no-map")
else:
    for node, addr in PE_ATU_NODES:
        pos = hw.find(node)
        end = hw.find("};", pos) if pos >= 0 else -1
        seg = hw[pos:end] if (pos >= 0 and end > pos) else ""
        check(addr in seg and "no-map;" in seg,
              "官方 DTS reserved-memory 有 %s no-map" % node)
check("realtek,wifi-wfo-radios" in ni_qm,
      "上游 ni_qm.c 用 DT realtek,wifi-wfo-radios 决定 WFO 池布局")
check("realtek,wifi-wfo-radios = <2>;" in hw,
      "官方 DTS &ni 声明 realtek,wifi-wfo-radios = <2>")

# 5) factory 校准单元（两板共用 0x2000/0x3000）。
check("wifi-calibration@2000" in hw and "wifi-calibration@3000" in hw,
      "官方 DTS 校准偏移 0x2000/0x3000")
check(hw.count("nvmem-cells = <&wifi_cal_") >= 2,
      "官方 DTS WiFi 节点绑定校准 nvmem cell")
check('volname = "factory"' in hw, "官方 DTS factory UBI volume")

# 6) 2.4G / 5G WiFi 面板灯（DT 驱动 rtw89 AP LED）。
for lbl, trig in (("LED_WLAN_5G", "phy1radio"), ("LED_WLAN_2G", "phy0radio")):
    i = hw.find('label = "%s"' % lbl)
    blk = hw[max(0, i - 200):i + 400] if i >= 0 else ""
    check(i >= 0, "官方 DTS 含 WiFi LED " + lbl)
    check("reg = <8>" in blk and "active-low" in blk,
          "%s 绑 GPIO8 active-low" % lbl)
    # 上游 PR#25 官方 DTS 的 led@8 无 default-trigger；仅显式声明时校验值。
    if "linux,default-trigger" in blk:
        check('linux,default-trigger = "%s"' % trig in blk,
              "%s default-trigger = %s（若声明）" % (lbl, trig))
check("linux,code = <KEY_LIGHTS_TOGGLE>;" in dts
      and "linux,code = <KEY_RFKILL>;" in dts,
      "上游按键键码 = 指示灯/无线（两板一致）")
check(not (SRC / "files/etc/rc.button/wps").exists()
      and not (SRC / "files/etc/rc.button/wlan").exists(),
      "不注入 wps/wlan 按键改名处理器（保留上游 rfkill）")
_rfkill = SRC / "target/linux/taurus/base-files/etc/rc.button/rfkill"
check(_rfkill.is_file() and "wifi_rfkill_set" in read(_rfkill)
      and "wifi reload" in read(_rfkill),
      "上游 rfkill 是两板共用的 Wi-Fi 开关处理器")

# 7) 板级专属硬件断言。
if BOARD == "pt1570-r10":
    # 温度：0xfffcd120 会开机即 critical trip（run#3 变砖），必须是 0xffffd120。
    check("deviation = <0xffffd120>" in dts, "官方 DTS thermal deviation 0xffffd120")
    check("deviation = <0xfffcd120>" not in dts, "官方 DTS 无致命 0xfffcd120")
    # 网口顺序（网友实机验证）：port@0=lan4 … port@3=lan1 + base_mac 反向绑定。
    for i in range(4):
        check(("port@%d {" % i) in dts, "官方 DTS port@%d present" % i)
    for i in range(1, 5):
        check(("nvmem-cells = <&base_mac %d>" % i) in dts,
              "官方 DTS LAN port binds base_mac %d" % i)
    check('label = "lan4"' in dts and 'label = "lan1"' in dts,
          "官方 DTS 网口 label 与面板丝印反向（lan1=面板口1）")
    # 面板灯：官方 01_leds 反向绑定 + DTS 电源灯 default-state=on。
    for pair in ['lan1" "LAN1" "LED_EPHY3', 'lan2" "LAN2" "LED_EPHY2',
                 'lan3" "LAN3" "LED_EPHY1', 'lan4" "LAN4" "LED_EPHY0',
                 'wan" "WAN" "LED_PPP_G']:
        check(pair in board_leds, "官方 01_leds 含绑定 " + pair)
    for lbl, pin, pol in [("LED_PPP_G", 2, "GPIO_ACTIVE_LOW"),
                          ("LED_PWR_G", 11, "GPIO_ACTIVE_HIGH"),
                          ("LED_FXS", 12, "GPIO_ACTIVE_HIGH"),
                          ("LED_EPHY0", 4, "GPIO_ACTIVE_LOW"),
                          ("LED_EPHY1", 3, "GPIO_ACTIVE_LOW"),
                          ("LED_EPHY2", 1, "GPIO_ACTIVE_LOW"),
                          ("LED_EPHY3", 0, "GPIO_ACTIVE_LOW"),
                          ("LED_WPS_G", 5, "GPIO_ACTIVE_HIGH"),
                          ("LED_USB0", 7, "GPIO_ACTIVE_HIGH"),
                          ("LED_USB1", 6, "GPIO_ACTIVE_LOW")]:
        i = dts.find('label = "%s"' % lbl)
        blk = dts[i:i + 200] if i >= 0 else ""
        check("gpios = <&gpio_bank0 %d %s>" % (pin, pol) in blk,
              "官方 DTS 灯 %s = gpio_bank0 %d %s" % (lbl, pin, pol))
    check('default-state = "on"' in dts[dts.find('label = "LED_PWR_G"'):][:200],
          "官方 DTS 电源灯 default-state = on")
    # WiFi LED 位于两个 PCIe wifi 节点（5G in pcie0, 2.4G in pcie1）。
    _p0 = dts.find("&pcie0_port {")
    _p1 = dts.find("&pcie1_port {")
    _w5 = dts.find('label = "LED_WLAN_5G"')
    _w2 = dts.find('label = "LED_WLAN_2G"')
    check(_p0 >= 0 and _p1 > _p0 and _p0 < _w5 < _p1 < _w2,
          "WiFi LED 位于两个 PCIe wifi 节点（5G in pcie0, 2.4G in pcie1）")
    check("usb-vbus-gpios = <&gpio_bank3 4 GPIO_ACTIVE_HIGH>" in dts,
          "官方 DTS usb_ssphy 声明 usb-vbus-gpios")
else:
    # 2.5G 口：HisGMII + serdes-option-mode=1 + port@6 = lan1 / 2500base-x。
    check("realtek,hisgmii" in hw and "realtek,serdes-option-mode = <1>" in hw,
          "官方 DTS 2.5G PHY = HisGMII + serdes-option-mode 1")
    check('phy-mode = "2500base-x"' in hw and 'label = "lan1"' in hw,
          "官方 DTS port@6 = lan1 / 2500base-x")
    # 面板灯：上游 PR#25（3208b1c）把 LED_EPHY0 作为 2.5G 面板灯。
    check('label = "LED_EPHY0"' in hw
          and 'gpios = <&gpio_bank0 4 GPIO_ACTIVE_LOW>' in hw,
          "官方 DTS 含 2.5G 面板灯 LED_EPHY0（bank0 4 ACTIVE_LOW）")
    for pair in ['lan2" "LAN2" "LED_EPHY1', 'lan3" "LAN3" "LED_EPHY2',
                 'lan4" "LAN4" "LED_EPHY3', 'wan" "WAN" "LED_PPP_G']:
        check(pair in board_leds, "官方 01_leds 含绑定 " + pair)
    for lbl, pin, pol in [("LED_PPP_G", 2, "GPIO_ACTIVE_LOW"),
                          ("LED_PWR_G", 11, "GPIO_ACTIVE_HIGH"),
                          ("LED_FXS", 12, "GPIO_ACTIVE_HIGH"),
                          ("LED_EPHY1", 3, "GPIO_ACTIVE_LOW"),
                          ("LED_EPHY2", 1, "GPIO_ACTIVE_LOW"),
                          ("LED_EPHY3", 0, "GPIO_ACTIVE_LOW"),
                          ("LED_WPS_G", 5, "GPIO_ACTIVE_HIGH"),
                          ("LED_USB0", 7, "GPIO_ACTIVE_HIGH")]:
        i = hw.find('label = "%s"' % lbl)
        blk = hw[i:i + 200] if i >= 0 else ""
        check("gpios = <&gpio_bank0 %d %s>" % (pin, pol) in blk,
              "官方 DTS 灯 %s = gpio_bank0 %d %s" % (lbl, pin, pol))
    check('default-state = "on"' in hw[hw.find('label = "LED_PWR_G"'):][:200],
          "官方 DTS 电源灯 default-state = on")
    # 温度：官方值与 exp 不同（exp=0xffffd120），但绝不能是致命的 0xfffcd120。
    check("deviation = <0xfffcd120>" not in hw, "官方 DTS 无致命 0xfffcd120")
    check("deviation = <" in dts, "官方 DTS 设置了 thermal deviation")
    i = hw.find("deviation = <")
    print("  INFO 官方 thermal deviation = %s（exp 变体为 0xffffd120，"
          "刷机后请对比 /sys/class/thermal/thermal_zone0/temp 读数）"
          % hw[i:i + 30].split("\n")[0].strip())
    # LED 挂在 &wifi5g / &wifi2g label 节点（板级 cu.dts）；更早版本挂在
    # &pcie0_port / &pcie1_port（dtsi）。两种写法都接受。
    _w5 = hw.find('label = "LED_WLAN_5G"')
    _w2 = hw.find('label = "LED_WLAN_2G"')
    _p0 = hw.find("&wifi5g {")
    _p1 = hw.find("&wifi2g {")
    if _p0 < 0 or _p1 < 0:
        _p0 = hw.find("&pcie0_port {")
        _p1 = hw.find("&pcie1_port {")
    check(_p0 >= 0 and _p1 > _p0 and _p0 < _w5 < _p1 < _w2,
          "WiFi LED 位于 5G/2.4G 两个 wifi 节点（&wifiX 或 &pcieX_port）")
    check('label = "LED_WLAN_5G"' in dts and 'label = "LED_WLAN_2G"' in dts,
          "WiFi LED 节点来自板级 cu.dts（上游官方）")
    check('label = "LED_WLAN_5G"' not in shared_dtsi
          and 'label = "LED_WLAN_2G"' not in shared_dtsi,
          "共享 dtsi 无重复 WiFi LED 节点")
    check("KEY_WPS_BUTTON" not in dts and "KEY_WLAN" not in dts,
          "上游 H10-CU 错误的 WPS/WLAN 键码已修正")
    check("gpios = <&gpio_bank3 7 GPIO_ACTIVE_LOW>;" in dts
          and "gpios = <&gpio_bank3 3 GPIO_ACTIVE_LOW>;" in dts,
          "H10-CU 按键 GPIO 3:7 / 3:3 与 R10 一致")

# 8) profile 包卫生 + 官方包完整性。
for pkg in ("wpad-mbedtls",):
    check((" %s " % pkg) not in mk and ("\t%s " % pkg) not in mk,
          "profile 已剥离不可用/冲突包: " + pkg)
check("kmod-rtl9617c-wfo" in mk, "官方 profile 含 kmod-rtl9617c-wfo")
check("kmod-rtw89-8852ce" in mk and "kmod-rtw89-8192xbe" in mk,
      "官方 profile 含 rtw89 双卡 kmod")

# 9) 预置 wireless overlay（模板渲染注入，个性化保留项）。
check("option channel '36'" in wireless and "option htmode 'HE160'" in wireless,
      "wireless overlay pins 5G to non-DFS channel 36 / HE160")
check("option channel '6'" in wireless and "option htmode 'HE40'" in wireless,
      "wireless overlay pins 2.4G to channel 6 / HE40")
check(wireless.count("option network 'lan'") >= 2,
      "both SSIDs are attached to br-lan")
check(injected_wireless == wireless,
      "wireless overlay injected into source files/")

# 10) 旧 exp 变体残留必须为零。
if BOARD == "pt1570-r10":
    check(not (SRC / "target/linux/taurus/dts/rtl9617c-pt1570-r10-rtw89.dts").exists(),
          "exp DTS 未被注入")
    check("youhua_pt1570_r10_rtw89_exp" not in mk, "exp profile 不在 image/Makefile")
    check("youhua,pt1570-r10-rtw89-exp" not in plat, "exp board 不在 platform.sh")
    check(not (SRC / "files/etc/uci-defaults/99-pt1570-r10-leds").exists(),
          "99-pt1570-r10-leds 未进镜像（官方 01_leds + DTS 已覆盖）")
    check(not (SRC / "files/etc/init.d/pt1570-usb-vbus").exists(),
          "pt1570-usb-vbus 未进镜像（官方 DTS usb-vbus-gpios 已覆盖）")
else:
    check(not (SRC / "target/linux/taurus/dts/rtl9617c-pt1570-h10-cu-rtw89.dts").exists(),
          "exp DTS 未被注入")
    check("youhua_pt1570_h10_cu_rtw89_exp" not in mk,
          "exp profile 不在 image/Makefile")
    check("youhua,pt1570-h10-cu-rtw89-exp" not in plat,
          "exp board 不在 platform.sh")
    check("youhua,pt1570-h10-cu-rtw89-exp" not in board_leds,
          "exp board 不在 board.d/01_leds")

# 11) 上游 feeds.conf.default 拼写修正（显式 SHA 回退时的兼容层）。
check("crysister/rtl9617c-packages.git" in feeds,
      "feed URL corrected to crysister/rtl9617c-packages.git")
check("cryster/rtl9617c-packages.git" not in feeds,
      "upstream typo cryster/... not present")

# 12) .config 断言（仅在 .config 非空时）。
if dotconfig.strip():
    required = [
        "CONFIG_TARGET_taurus_generic_DEVICE_%s=y" % PROFILE,
        "CONFIG_PACKAGE_kmod-gpio-button-hotplug=y",
        "CONFIG_PACKAGE_kmod-rtw89-pci=y",
        "CONFIG_PACKAGE_kmod-rtw89-8852ce=y",
        "CONFIG_PACKAGE_kmod-rtw89-8192xbe=y",
        "CONFIG_PACKAGE_kmod-rtl9617c-wfo=y",
        "CONFIG_PACKAGE_rtl8852ce-ap-firmware=y",
        "CONFIG_PACKAGE_rtl8192xbe-ap-firmware=y",
        "CONFIG_PACKAGE_wpad-openssl=y",
        "CONFIG_PACKAGE_hostapd-common=y",
        "CONFIG_PACKAGE_wifi-scripts=y",
        "CONFIG_WIFI_SCRIPTS_UCODE=y",
        "CONFIG_PACKAGE_iw=y",
        "CONFIG_PACKAGE_fitblk=y",
        "CONFIG_PACKAGE_rtl9617c-pon-control=y",
        "CONFIG_PACKAGE_luci-app-rtl9617c-pon=y",
        "CONFIG_PACKAGE_luci-i18n-rtl9617c-iptv-v2-zh-cn=y",
        "CONFIG_DEVEL=y",
        "CONFIG_CCACHE=y",
        'CONFIG_CCACHE_DIR="/mnt/build_wrt/.ccache"',
    ]
    for sym in required:
        check(sym in dotconfig, ".config " + sym)
    check("CONFIG_PACKAGE_wpad-mbedtls=y" not in dotconfig,
          ".config 未同时选 wpad-mbedtls（与 wpad-openssl 冲突）")
    check("CONFIG_PACKAGE_kmod-rtl-ax-ap=y" not in dotconfig
          and "rtl_ax_ap" not in dotconfig,
          "no private rtl_ax_ap in .config")

# 13) 无私有驱动资产、apk 公钥齐备。
check(not (SRC / "board/wifi/rtl_ax_ap").exists(),
      "no private rtl_ax_ap source in tree")
for key in ("openwrt-snapshots.pem", "immortalwrt-25.12.pem",
            "openwrt-25.12.pem"):
    kp = ROOT / "scripts/apk-keys" / key
    check(kp.is_file() and kp.stat().st_size > 100,
          "apk key asset present: " + key)
    ktext = read(kp)
    check("-----BEGIN PUBLIC KEY-----" in ktext
          and "-----END PUBLIC KEY-----" in ktext,
          "apk key asset is valid PEM: " + key)

if errors:
    print("\n%d assertion(s) FAILED:" % len(errors), file=sys.stderr)
    for e in errors:
        print("  - " + e, file=sys.stderr)
    sys.exit(1)
print("\nALL ASSERTIONS PASSED")
