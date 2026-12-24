#!/usr/bin/env python3
"""Static assertions for the PT1570-H10-CU firmware build (upstream official board).

2026-12-07 第二步迁移：板级 DTS / device profile / platform.sh / board.d 全部改用
上游官方资产（rtl9617c-pt1570-h10-cu.dts + youhua_pt1570_h10_cu_2p5g，
compatible = youhua,pt1570-h10-cu-2p5g）。本脚本不再校验自维护 exp 变体，改为校验
「上游官方资产确实覆盖了 exp 变体里所有关键点」+「个性化资产仍被注入」。
"""
import os
import pathlib
import sys

SRC = pathlib.Path(os.environ.get("SRC_DIR", "."))
ASSETS = pathlib.Path(os.environ.get(
    "ASSET_DIR", os.environ.get("GITHUB_WORKSPACE", ".")))
ROOT = pathlib.Path(os.environ.get(
    "GITHUB_WORKSPACE", ASSETS.parent.parent))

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


DTS_REL = "target/linux/taurus/dts/rtl9617c-pt1570-h10-cu.dts"
COMPAT = "youhua,pt1570-h10-cu-2p5g"
PROFILE = "youhua_pt1570_h10_cu_2p5g"

cfg = read(SRC / "target/linux/taurus/config-6.18")
dotconfig = read(SRC / ".config")
dtsi = read(SRC / "target/linux/taurus/dts/rtk-taurus.dtsi")
dts = read(SRC / DTS_REL)   # 板级壳: compatible / keys / thermal / usb1
H10_DTSI_REL = "target/linux/taurus/dts/rtl9617c-pt1570-h10.dtsi"
h10dtsi = read(SRC / H10_DTSI_REL)
hw = dts + "\n" + h10dtsi   # 上游 7b7d607f 拆分后多数属性在 dtsi
mk = read(SRC / "target/linux/taurus/image/Makefile")
plat = read(SRC / "target/linux/taurus/base-files/lib/upgrade/platform.sh")
board_net = read(SRC / "target/linux/taurus/base-files/etc/board.d/02_network")
board_leds = read(SRC / "target/linux/taurus/base-files/etc/board.d/01_leds")
wireless = read(ASSETS / "files/etc/config/wireless")
realtek_mk = read(SRC / "package/kernel/mac80211/realtek.mk")
ni_qm = read(SRC / "target/linux/taurus/files-6.18/drivers/net/ethernet/"
             "realtek/rtl9617c/ni/ni_qm.c")
fw_dir = SRC / "target/linux/taurus/embedded-firmware/rtw89"

print("=== verify.py (PT1570-H10-CU / upstream official board) ===")

# 1) 上游官方板级资产齐备（本仓库不再注入 DTS / profile / 白名单 / board.d）。
check(dts != "", "上游官方 DTS 存在: " + DTS_REL)
check(h10dtsi != "", "上游共享 dtsi 存在: " + H10_DTSI_REL)
check('compatible = "%s"' % COMPAT in hw, "官方 DTS 根 compatible 首项 = " + COMPAT)
check("define Device/%s" % PROFILE in mk, "上游 image/Makefile 含 profile " + PROFILE)
check("DEVICE_DTS := rtl9617c-pt1570-h10-cu" in mk, "profile 指向官方 DTS")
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
check("CONFIG_RTW89_8192XBE=y" not in cfg
      and "CONFIG_RTW89_8852CE=y" not in cfg,
      "old built-in CONFIG_RTW89_* removed from target config")


def node_block(text, head):
    i = text.find(head)
    if i < 0:
        return ""
    j = text.find("\n};", i)
    return text[i:j] if j > 0 else text[i:]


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
      "2.4G rfe-type = <50>（H10-CU 无外置 FEM → iFEM）")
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
check("pe-atu-shadow@fc00000" in hw and "0x0fc00000" in hw
      and "0x1fc00000" in hw and "no-map;" in hw,
      "官方 DTS reserved-memory 有 pe-atu-shadow no-map")
check("realtek,wifi-wfo-radios" in ni_qm,
      "上游 ni_qm.c 用 DT realtek,wifi-wfo-radios 决定 WFO 池布局")
check("realtek,wifi-wfo-radios = <2>;" in hw,
      "官方 DTS &ni 声明 realtek,wifi-wfo-radios = <2>")

# 5) 2.5G 口：HisGMII + serdes-option-mode=1 + port@6 = lan1 / 2500base-x。
check("realtek,hisgmii" in hw and "realtek,serdes-option-mode = <1>" in hw,
      "官方 DTS 2.5G PHY = HisGMII + serdes-option-mode 1")
check('phy-mode = "2500base-x"' in hw and 'label = "lan1"' in hw,
      "官方 DTS port@6 = lan1 / 2500base-x")

# 6) 面板灯：上游 PR#25（3208b1c）把 LED_EPHY0 作为 2.5G 面板灯
#    （gpio_bank0 4 ACTIVE_LOW，01_leds 绑 lan1），jack lamp 仍由 PHY engine 驱动。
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

# 7) 温度：官方值与 exp 不同（exp=0xffffd120），但绝不能是致命的 0xfffcd120。
check("deviation = <0xfffcd120>" not in hw, "官方 DTS 无致命 0xfffcd120")
check("deviation = <" in dts, "官方 DTS 设置了 thermal deviation")
i = hw.find("deviation = <")
print("  INFO 官方 thermal deviation = %s（exp 变体为 0xffffd120，"
      "刷机后请对比 /sys/class/thermal/thermal_zone0/temp 读数）"
      % hw[i:i + 30].split("\n")[0].strip())


# 7b) 2.4G / 5G WiFi 面板灯（DT 驱动 rtw89 AP LED，2026-12-08 修复）。
#     老版硬编码 GPIO8 active-low；新版要求 wifi 节点带 leds 子节点。
for lbl, trig in (("LED_WLAN_5G", "phy1radio"), ("LED_WLAN_2G", "phy0radio")):
    i = hw.find('label = "%s"' % lbl)
    blk = hw[max(0, i - 200):i + 400] if i >= 0 else ""
    check(i >= 0, "官方 DTS 含 WiFi LED " + lbl)
    check("reg = <8>" in blk and "active-low" in blk,
          "%s 绑 GPIO8 active-low" % lbl)
    # 上游 PR#25 官方 DTS 的 led@8 无 default-trigger；130 补丁不读该属性，
    # trigger 由 init.d/pt1570-wifi-leds 运行时绑 netdev。仅显式声明时校验值。
    if 'linux,default-trigger' in blk:
        check('linux,default-trigger = "%s"' % trig in blk,
              "%s default-trigger = %s（若声明）" % (lbl, trig))
# 上游 ea14dde6 后 LED 挂在 &wifi5g / &wifi2g label 节点（板级 cu.dts）；
# 更早版本挂在 &pcie0_port / &pcie1_port（dtsi）。两种写法都接受：
# 校验 5G 灯在 5G 节点区间、2.4G 灯在 2.4G 节点区间。
_w5 = hw.find('label = "LED_WLAN_5G"')
_w2 = hw.find('label = "LED_WLAN_2G"')
_p0 = hw.find("&wifi5g {")
_p1 = hw.find("&wifi2g {")
if _p0 < 0 or _p1 < 0:   # 旧结构回退：LED 挂在 dtsi 的 pcie port 下
    _p0 = hw.find("&pcie0_port {")
    _p1 = hw.find("&pcie1_port {")
check(_p0 >= 0 and _p1 > _p0 and _p0 < _w5 < _p1 < _w2,
      "WiFi LED 位于 5G/2.4G 两个 wifi 节点（&wifiX 或 &pcieX_port）")
# 上游 ea14dde6 后 LED 节点在板级 cu.dts；共享 dtsi 不得再含（防双重 label）
check('label = "LED_WLAN_5G"' in dts and 'label = "LED_WLAN_2G"' in dts,
      "WiFi LED 节点来自板级 cu.dts（上游官方）")
check('label = "LED_WLAN_5G"' not in h10dtsi and 'label = "LED_WLAN_2G"' not in h10dtsi,
      "共享 dtsi 无重复 WiFi LED 节点")
_common = ROOT / "scripts/files-common"
_led_init = os.path.join(SRC, "files/etc/init.d/pt1570-wifi-leds")
check((_common / "etc/init.d/pt1570-wifi-leds").is_file(),
      "pt1570-wifi-leds 仅有共享单一事实源")
check(os.path.isfile(_led_init) and "LED_WLAN_5G" in read(_led_init),
      "pt1570-wifi-leds trigger 兜底脚本已注入 rootfs")
check("netdev" in read(_led_init) and "ap_netdev_for_band" in read(_led_init),
      "pt1570-wifi-leds 使用 AP netdev + link/tx/rx（不依赖 phyXradio）")
_btn_dir = SRC / "files/etc/rc.button"
_lights = _btn_dir / "lights_toggle"
_rfkill = SRC / "target/linux/taurus/base-files/etc/rc.button/rfkill"
# 上游 H10-CU DTS 把两个按键写成 KEY_WPS_BUTTON/KEY_WLAN；构建时必须改成
# 与用户提交的 R10 上游一致的 KEY_LIGHTS_TOGGLE/KEY_RFKILL。
check("linux,code = <KEY_LIGHTS_TOGGLE>;" in dts
      and "linux,code = <KEY_RFKILL>;" in dts,
      "H10-CU DTS 按键键码与 R10 一致（指示灯/无线）")
check("KEY_WPS_BUTTON" not in dts and "KEY_WLAN" not in dts,
      "上游 H10-CU 错误的 WPS/WLAN 键码已修正")
check("gpios = <&gpio_bank3 7 GPIO_ACTIVE_LOW>;" in dts
      and "gpios = <&gpio_bank3 3 GPIO_ACTIVE_LOW>;" in dts,
      "H10-CU 按键 GPIO 3:7 / 3:3 与 R10 一致")
check((_common / "etc/rc.button/lights_toggle").is_file()
      and not (_common / "etc/rc.button/wlan").exists(),
      "灯键仅有共享单一事实源，不再保留本地 WPS 处理器副本")
check(_lights.is_file(), "rc.button/lights_toggle 已注入 rootfs")
check(not (_btn_dir / "wps").exists() and not (_btn_dir / "wlan").exists(),
      "键码修正后不再注入 wps/wlan 兼容软链")
check(_rfkill.is_file() and "wifi_rfkill_set" in read(_rfkill)
      and "wifi reload" in read(_rfkill),
      "上游 rfkill 是两板共用的 Wi-Fi 开关处理器")
_lights_txt = read(_lights)
check("LED" in _lights_txt and "pt1570-wifi-leds apply" in _lights_txt
      and "/etc/rc.wps" not in _lights_txt,
      "灯键处理器不调用 WPS，恢复分支重绑 WiFi 灯")
check("restore_phy_leds" in _lights_txt,
      "灯键含 restore_phy_leds")
check("uptime_cs" in _lights_txt and "rtl9617c_lights_toggle.ts" in _lights_txt
      and "bounce ignored" in _lights_txt,
      "灯键融合上游 150cs 防抖（双写时间戳）")

# 8) factory 校准单元。
check("wifi-calibration@2000" in hw and "wifi-calibration@3000" in hw,
      "官方 DTS 校准偏移 0x2000/0x3000")
check(hw.count("nvmem-cells = <&wifi_cal_") >= 2,
      "官方 DTS WiFi 节点绑定校准 nvmem cell")
check('volname = "factory"' in hw, "官方 DTS factory UBI volume")

# 9) profile 包卫生 + 官方包完整性。
for pkg in ("tc", "mtr", "conntrack-tools", "wpad-mbedtls"):
    check((" %s " % pkg) not in mk and ("\t%s " % pkg) not in mk,
          "profile 已剥离不可用/冲突包: " + pkg)
check("kmod-rtl9617c-wfo" in mk, "官方 profile 含 kmod-rtl9617c-wfo")
check("kmod-rtw89-8852ce" in mk and "kmod-rtw89-8192xbe" in mk,
      "官方 profile 含 rtw89 双卡 kmod")

# 10) 共享 140 iFEM 补丁（个性化保留项）。
shared_patch = ASSETS / "../../scripts/patches-shared/140-wifi-rtw89-8192xb-ifem-txpwr-limit.patch"
check(shared_patch.is_file(),
      "canonical shared 140 patch exists in scripts/patches-shared")
txpwr_fix = read(SRC / "package/kernel/mac80211/patches/rtl" /
                 "140-wifi-rtw89-8192xb-ifem-txpwr-limit.patch")
check("rtw89_is_8192xb_ifem" in txpwr_fix
      and "rtw89_ap_fw_use_byr_txpwr" in txpwr_fix
      and "rtw89_core_set_chip_txpwr(rtwdev);" not in txpwr_fix,
      "shared patch 140 injected (new 131 baseline, no start_ap re-apply hack)")

# 11) 2.5G PHY 灯覆盖脚本（个性化保留项）。
# 2026-12-07：从 uci-defaults 挪到 init.d。run107 实机验证 uci-defaults 阶段
# mdio:06 尚未 probe，LED sysfs 不存在 → 探测失败后脚本被静默删除。
led_src = SRC / "files/etc/init.d/pt1570-h10-cu-leds"
check(led_src.is_file(), "init.d/pt1570-h10-cu-leds injected into rootfs files/")
check(not (SRC / "files/etc/uci-defaults/93-pt1570-h10-cu-leds").exists(),
      "旧的 uci-defaults/93-pt1570-h10-cu-leds 已移除")
led = read(led_src)
check(COMPAT in led, "LED 脚本匹配官方 board_name " + COMPAT)
check("netdev" in led and "lan1" in led,
      "LED 脚本把 2.5G PHY 灯绑到 lan1 的 netdev trigger")
check("USE_PROCD=1" in led and "START=95" in led,
      "LED 脚本是 procd oneshot（START=95）")
check("/sys/class/leds/*mdio:06*:blue:lan" in led and "sleep" in led,
      "LED 脚本会轮询等待 2.5G PHY LED sysfs 就绪")

# 11b) PON OMCI nvmem 扩展（吸收 crysister 实现）。
pon_h = read(SRC / "target/linux/taurus/files-6.18/drivers/net/ethernet/"
                   "realtek/rtl9617c/pon/pon.h")
pon_main = read(SRC / "target/linux/taurus/files-6.18/drivers/net/ethernet/"
                     "realtek/rtl9617c/pon/pon_main.c")
dts_txt = read(SRC / "target/linux/taurus/dts/rtl9617c-pt1570-h10-cu.dts") + "\n" + h10dtsi
for field in ("factory_vendor_id", "factory_oam_model", "factory_equipment_id",
              "factory_hardware_version", "factory_software_version",
              "factory_omcc_version"):
    check(field in pon_h and field in pon_main,
          "PON 驱动含字段/sysfs 属性 " + field)
for cell in ("pon-vendor-id", "oam-model", "equipment-id",
             "hardware-version", "software-version", "omcc-version"):
    check(cell in dts_txt, "DTS 声明 nvmem cell " + cell)
check("rtl_pon_factory_serial(" not in pon_main,
      "旧的 rtl_pon_factory_serial() 已替换为通用读取函数")
check("rtl_pon_factory_optional_string" in pon_main,
      "可选 cell 缺失时不致命（optional 读取）")

# 12) 内核内嵌固件 + regulatory.db（rootfs 挂载前必须可用）。
check('CONFIG_EXTRA_FIRMWARE="rtw89/rtw8852c_fw.bin' in cfg,
      "rtw89 fallback firmware baked into kernel")
check("CONFIG_EXTRA_FIRMWARE=" in cfg and "regulatory.db" in cfg,
      "regulatory.db baked into kernel")
for name in ("rtw8852c_fw.bin", "rtw8192xb_fw.bin"):
    check((fw_dir / name).is_file() and (fw_dir / name).stat().st_size > 0,
          "fallback firmware blob present: " + name)
bf_fw = SRC / "target/linux/taurus/base-files/lib/firmware"
for name in ("regulatory.db", "regulatory.db.p7s", "rtw89/rtw8852c_fw.bin"):
    check(not (bf_fw / name).exists(),
          "no base-files firmware conflict: " + name)

# 13) 预置 wireless overlay（个性化保留项）。
check("option channel '36'" in wireless and "option htmode 'HE160'" in wireless,
      "wireless overlay pins 5G to non-DFS channel 36 / HE160")
check("option channel '6'" in wireless and "option htmode 'HE40'" in wireless,
      "wireless overlay pins 2.4G to channel 6 / HE40")
check(wireless.count("option network 'lan'") >= 2,
      "both SSIDs are attached to br-lan")
check(read(SRC / "files/etc/config/wireless") == wireless,
      "wireless overlay injected into source files/")

# 14) exp 变体残留必须为零。
check(not (SRC / "target/linux/taurus/dts/rtl9617c-pt1570-h10-cu-rtw89.dts").exists(),
      "exp DTS 未被注入")
check("youhua_pt1570_h10_cu_rtw89_exp" not in mk, "exp profile 不在 image/Makefile")
check("youhua,pt1570-h10-cu-rtw89-exp" not in plat, "exp board 不在 platform.sh")
check("youhua,pt1570-h10-cu-rtw89-exp" not in board_leds,
      "exp board 不在 board.d/01_leds")

# 15) .config 断言（仅在 .config 非空时）。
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
        "CONFIG_DRIVER_11AC_SUPPORT=y",
        "CONFIG_DRIVER_11AX_SUPPORT=y",
        "CONFIG_PACKAGE_wpad-openssl=y",
        "CONFIG_PACKAGE_hostapd-common=y",
        "CONFIG_PACKAGE_wifi-scripts=y",
        "CONFIG_WIFI_SCRIPTS_UCODE=y",
        "CONFIG_PACKAGE_iw=y",
        "CONFIG_PACKAGE_fitblk=y",
        "CONFIG_PACKAGE_rtl9617c-pon-control=y",
        "CONFIG_PACKAGE_luci-app-rtl9617c-pon=y",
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

# 16) apk 公钥齐备。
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
