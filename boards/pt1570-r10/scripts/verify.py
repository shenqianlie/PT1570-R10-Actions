#!/usr/bin/env python3
"""Static assertions for the PT1570-R10 firmware build (upstream official board).

2026-12-07 第二步迁移：板级 DTS / device profile / platform.sh / board.d 全部改用
上游官方资产（rtl9617c-pt1570-r10-4ge.dts + youhua_pt1570_r10_4ge，
compatible = youhua,pt1570-r10-4ge）。本脚本不再校验自维护 exp 变体，改为校验
「上游官方资产确实覆盖了 exp 变体里所有关键点」+「个性化资产仍被注入」。
"""
import os
import pathlib
import sys

SRC = pathlib.Path(os.environ.get("SRC_DIR", "."))
ASSETS = pathlib.Path(os.environ.get(
    "ASSET_DIR", os.environ.get("GITHUB_WORKSPACE", ".")))
ROOT = pathlib.Path(os.environ.get(
    "GITHUB_WORKSPACE", os.path.dirname(os.path.dirname(ASSETS))))

errors = []


def check(cond, msg):
    if cond:
        print("  OK   " + msg)
    else:
        errors.append(msg)
        print("  FAIL " + msg, file=sys.stderr)


def read(path):
    try:
        with open(path, encoding="utf-8", errors="ignore") as f:
            return f.read()
    except Exception:
        return ""


DTS_REL = "target/linux/taurus/dts/rtl9617c-pt1570-r10-4ge.dts"
COMPAT = "youhua,pt1570-r10-4ge"
PROFILE = "youhua_pt1570_r10_4ge"

cfg = read(os.path.join(SRC, "target/linux/taurus/config-6.18"))
dtsi = read(os.path.join(SRC, "target/linux/taurus/dts/rtk-taurus.dtsi"))
dts = read(os.path.join(SRC, DTS_REL))
mk = read(os.path.join(SRC, "target/linux/taurus/image/Makefile"))
plat = read(os.path.join(SRC, "target/linux/taurus/base-files/lib/upgrade/platform.sh"))
board_net = read(os.path.join(SRC, "target/linux/taurus/base-files/etc/board.d/02_network"))
board_leds = read(os.path.join(SRC, "target/linux/taurus/base-files/etc/board.d/01_leds"))
dotconfig = read(os.path.join(SRC, ".config"))
feeds = read(os.path.join(SRC, "feeds.conf.default"))
realtek_mk = read(os.path.join(SRC, "package/kernel/mac80211/realtek.mk"))
wireless = read(os.path.join(ASSETS, "files/etc/config/wireless"))
ni_qm = read(os.path.join(
    SRC, "target/linux/taurus/files-6.18/drivers/net/ethernet/realtek/"
         "rtl9617c/ni/ni_qm.c"))

print("=== verify.py (PT1570-R10 / upstream official board) ===")

# 1) 上游官方板级资产齐备（本仓库不再注入 DTS / profile / 白名单 / board.d）。
check(dts != "", "上游官方 DTS 存在: " + DTS_REL)
check('compatible = "%s"' % COMPAT in dts, "官方 DTS 根 compatible 首项 = " + COMPAT)
check("define Device/%s" % PROFILE in mk, "上游 image/Makefile 含 profile " + PROFILE)
check("DEVICE_DTS := rtl9617c-pt1570-r10-4ge" in mk, "profile 指向官方 DTS")
check(plat.count(COMPAT) >= 2, "platform.sh 两个 case 都放行 " + COMPAT)
check(COMPAT in board_net, "board.d/02_network 已注册 " + COMPAT)
check(COMPAT in board_leds, "board.d/01_leds 已注册 " + COMPAT)

# 2) rtw89 上游布局：AP firmware 包 + mac80211 补丁（新旧命名都接受）。
check(os.path.isfile(os.path.join(SRC, "package/firmware/rtw89-ap-firmware/Makefile")),
      "upstream rtw89-ap-firmware package present")
for n, names in enumerate([
    ("104-wifi-rtw89-ap-firmware-variant.patch", "100-wifi-rtw89-ap-firmware-variant.patch"),
    ("105-wifi-rtw89-factory-calibration.patch", "101-wifi-rtw89-factory-calibration.patch"),
    ("111-wifi-rtw89-8852c-ap-firmware-support.patch", "102-wifi-rtw89-8852c-ap-firmware-support.patch"),
    ("121-wifi-rtw89-add-8192xbe.patch", "103-wifi-rtw89-add-8192xbe.patch"),
], start=1):
    check(any(os.path.isfile(os.path.join(
        SRC, "package/kernel/mac80211/patches/rtl", name)) for name in names),
        "mac80211 rtw89 patch %d present" % n)
check("KernelPackage/rtw89-8192xbe" in realtek_mk,
      "realtek.mk has rtw89-8192xbe kernel package")
check("CONFIG_RTW89_8192XBE=y" not in cfg,
      "old built-in CONFIG_RTW89_8192XBE removed from target config")


def node_block(text, head):
    i = text.find(head)
    if i < 0:
        return ""
    j = text.find("\n};", i)
    return text[i:j] if j > 0 else text[i:]


pcie0 = node_block(dts, "&pcie0_port")
pcie1 = node_block(dts, "&pcie1_port")

# 3) 关键硬件属性（等价于旧 exp DTS 的全部守卫）。
check("reset-gpios = <&gpio_bank3 5 GPIO_ACTIVE_LOW>" in dts,
      "官方 DTS &pcie0 reset-gpios bank3 pin5 (5G PERST#)")
check("reset-gpios = <&gpio_bank3 6 GPIO_ACTIVE_LOW>" in dts,
      "官方 DTS &pcie1 reset-gpios bank3 pin6 (2.4G PERST#)")
check("irq-affinity = <1>" in dts and "irq-affinity = <2>" in dts,
      "官方 DTS PCIe IRQ affinity pinned for both radios")
check("pcie0_port:" in dtsi and "pcie1_port:" in dtsi,
      "DTSI exposes pcie0_port/pcie1_port")
check("pci10ec,c852" in pcie0 and "realtek,ap-firmware" in pcie0,
      "5G 节点 = pci10ec,c852 + AP firmware")
check("pci10ec,0192" in pcie1, "2.4G 节点 = pci10ec,0192")
check("realtek,rfe-type = <54>" in pcie0, "5G rfe-type = <54>")
check("realtek,rfe-type = <50>" in pcie1,
      "2.4G rfe-type = <50>（R10 无外置 FEM → iFEM）")
check("realtek,preserve-xtal-si-ctrl" in pcie0,
      "5G 节点声明 preserve-xtal-si-ctrl（冷启动 XTAL 保留）")
check("realtek,preserve-xtal-trim" in pcie1,
      "2.4G 节点声明 preserve-xtal-trim")
for xtal_patch, gate in [
    ("111-wifi-rtw89-8852c-ap-firmware-support.patch", "realtek,preserve-xtal-si-ctrl"),
    ("121-wifi-rtw89-add-8192xbe.patch", "realtek,preserve-xtal-trim"),
]:
    xp = read(os.path.join(SRC, "package/kernel/mac80211/patches/rtl", xtal_patch))
    check(gate in xp and "of_property_read_bool" in xp,
          "upstream %s carries DTB XTAL gate '%s'" % (xtal_patch, gate))

# 4) 温度：0xfffcd120 会开机即 critical trip（run#3 变砖），必须是 0xffffd120。
check("deviation = <0xffffd120>" in dts, "官方 DTS thermal deviation 0xffffd120")
check("deviation = <0xfffcd120>" not in dts, "官方 DTS 无致命 0xfffcd120")

# 5) WFO / PE：ATU 窗口隔离 + NI 缓冲池布局 DT gate。
check("pe-atu-shadow@fc00000" in dts and "0x0fc00000" in dts
      and "0x1fc00000" in dts and "no-map;" in dts,
      "官方 DTS reserved-memory 有 pe-atu-shadow no-map")
check("realtek,wifi-wfo-radios" in ni_qm,
      "上游 ni_qm.c 用 DT realtek,wifi-wfo-radios 决定 WFO 池布局")
check("realtek,wifi-wfo-radios = <2>;" in dts,
      "官方 DTS &ni 声明 realtek,wifi-wfo-radios = <2>")

# 6) 网口顺序（网友实机验证）：port@0=lan4 … port@3=lan1 + base_mac 反向绑定。
for i in range(4):
    check(("port@%d {" % i) in dts, "官方 DTS port@%d present" % i)
for i in range(1, 5):
    check(("nvmem-cells = <&base_mac %d>" % i) in dts,
          "官方 DTS LAN port binds base_mac %d" % i)
check('label = "lan4"' in dts and 'label = "lan1"' in dts,
      "官方 DTS 网口 label 与面板丝印反向（lan1=面板口1）")

# 7) 面板灯：官方 01_leds 反向绑定 + DTS 电源灯 default-state=on。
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


# 7b) 2.4G / 5G WiFi 面板灯（DT 驱动 rtw89 AP LED，2026-12-08 修复）。
#     老版硬编码 GPIO8 active-low；新版要求 wifi 节点带 leds 子节点。
for lbl, trig in (("LED_WLAN_5G", "phy1radio"), ("LED_WLAN_2G", "phy0radio")):
    i = dts.find('label = "%s"' % lbl)
    blk = dts[max(0, i - 200):i + 400] if i >= 0 else ""
    check(i >= 0, "官方 DTS 含 WiFi LED " + lbl)
    check("reg = <8>" in blk and "active-low" in blk,
          "%s 绑 GPIO8 active-low" % lbl)
    # 上游 PR#25 官方 DTS 的 led@8 无 default-trigger；130 补丁不读该属性，
    # trigger 由 init.d/pt1570-wifi-leds 运行时绑 netdev。仅显式声明时校验值。
    if 'linux,default-trigger' in blk:
        check('linux,default-trigger = "%s"' % trig in blk,
              "%s default-trigger = %s（若声明）" % (lbl, trig))
# dts 里端口是引用写法 &pcie0_port { ... };（label 定义写法只在 dtsi）。
# 同时校验两颗灯分别落在 5G / 2.4G 节点区间内。
_p0 = dts.find("&pcie0_port {")
_p1 = dts.find("&pcie1_port {")
_w5 = dts.find('label = "LED_WLAN_5G"')
_w2 = dts.find('label = "LED_WLAN_2G"')
check(_p0 >= 0 and _p1 > _p0 and _p0 < _w5 < _p1 < _w2,
      "WiFi LED 位于两个 PCIe wifi 节点（5G in pcie0, 2.4G in pcie1）")
_common = ROOT / "scripts/files-common"
_led_init = os.path.join(SRC, "files/etc/init.d/pt1570-wifi-leds")
check((_common / "etc/init.d/pt1570-wifi-leds").is_file(),
      "pt1570-wifi-leds 仅有共享单一事实源")
check(os.path.isfile(_led_init) and "LED_WLAN_5G" in read(_led_init),
      "pt1570-wifi-leds trigger 兜底脚本已注入 rootfs")
check("netdev" in read(_led_init) and "ap_netdev_for_band" in read(_led_init),
      "pt1570-wifi-leds 使用 AP netdev + link/tx/rx（不依赖 phyXradio）")
_btn = SRC / "files/etc/rc.button/lights_toggle"
check((_common / "etc/rc.button/lights_toggle").is_file(),
      "lights_toggle 仅有共享单一事实源")
check(_btn.is_file(), "rc.button/lights_toggle 已注入 rootfs")
_btn_txt = read(_btn)
check("pt1570-wifi-leds apply" in _btn_txt and "/etc/rc.wps" not in _btn_txt,
      "灯键只切灯、恢复分支重绑 WiFi 灯，不调用 WPS")
check("restore_phy_leds" in _btn_txt,
      "灯键含 restore_phy_leds")
check("uptime_cs" in _btn_txt and "rtl9617c_lights_toggle.ts" in _btn_txt
      and "bounce ignored" in _btn_txt,
      "灯键融合上游 150cs 防抖（双写时间戳）")
check("linux,code = <KEY_LIGHTS_TOGGLE>;" in dts
      and "linux,code = <KEY_RFKILL>;" in dts,
      "R10 上游按键键码 = 指示灯/无线（H10-CU 构建时对齐此项）")
_rfkill = os.path.join(SRC, "target/linux/taurus/base-files/etc/rc.button/rfkill")
check(os.path.isfile(_rfkill) and "wifi_rfkill_set" in read(_rfkill)
      and "wifi reload" in read(_rfkill),
      "上游 rfkill 是两板共用的 Wi-Fi 开关处理器")
check(not (SRC / "files/etc/rc.button/wps").exists()
      and not (SRC / "files/etc/rc.button/wlan").exists(),
      "R10 Wi-Fi 键保留上游 rfkill，不注入 H10-CU 的按键改名处理器")

# 8) USB VBUS 由官方 DTS usb-vbus-gpios 提供（替代已删除的 init.d 脚本）。
check("usb-vbus-gpios = <&gpio_bank3 4 GPIO_ACTIVE_HIGH>" in dts,
      "官方 DTS usb_ssphy 声明 usb-vbus-gpios")

# 9) factory 校准单元。
check("wifi-calibration@2000" in dts and "wifi-calibration@3000" in dts,
      "官方 DTS 校准偏移 0x2000/0x3000（R10 TYFC0003）")
check(dts.count("nvmem-cells = <&wifi_cal_") >= 2,
      "官方 DTS WiFi 节点绑定校准 nvmem cell")
check('volname = "factory"' in dts, "官方 DTS factory UBI volume")

# 10) profile 包卫生 + 官方包完整性。
for pkg in ("tc", "mtr", "conntrack-tools", "wpad-mbedtls"):
    check((" %s " % pkg) not in mk and ("\t%s " % pkg) not in mk,
          "profile 已剥离不可用/冲突包: " + pkg)
check("kmod-rtl9617c-wfo" in mk, "官方 profile 含 kmod-rtl9617c-wfo")
check("kmod-rtw89-8852ce" in mk and "kmod-rtw89-8192xbe" in mk,
      "官方 profile 含 rtw89 双卡 kmod")

# 11) 共享 140 iFEM 补丁（个性化保留项）。
canonical = os.path.join(ASSETS, "..", "..", "scripts", "patches-shared",
                         "140-wifi-rtw89-8192xb-ifem-txpwr-limit.patch")
check(os.path.isfile(canonical),
      "canonical shared 140 patch exists in scripts/patches-shared")
txpwr_fix = read(os.path.join(SRC, "package/kernel/mac80211/patches/rtl",
                              "140-wifi-rtw89-8192xb-ifem-txpwr-limit.patch"))
check("rtw89_is_8192xb_ifem" in txpwr_fix
      and "rtw89_ap_fw_use_byr_txpwr" in txpwr_fix
      and "rtw89_core_set_chip_txpwr(rtwdev);" not in txpwr_fix,
      "shared patch 140 injected (new 131 baseline, no start_ap re-apply hack)")

# 12) 预置 wireless overlay（个性化保留项）。
check("option channel '36'" in wireless and "option htmode 'HE160'" in wireless,
      "wireless overlay pins 5G to non-DFS channel 36 / HE160")
check("option channel '6'" in wireless and "option htmode 'HE40'" in wireless,
      "wireless overlay pins 2.4G to channel 6 / HE40")
check(wireless.count("option network 'lan'") >= 2,
      "both SSIDs are attached to br-lan")
check(read(os.path.join(SRC, "files/etc/config/wireless")) == wireless,
      "wireless overlay injected into source files/")

# 13) exp 变体残留必须为零。
check(not os.path.exists(os.path.join(
    SRC, "target/linux/taurus/dts/rtl9617c-pt1570-r10-rtw89.dts")),
    "exp DTS 未被注入")
check("youhua_pt1570_r10_rtw89_exp" not in mk, "exp profile 不在 image/Makefile")
check("youhua,pt1570-r10-rtw89-exp" not in plat, "exp board 不在 platform.sh")
check(not os.path.exists(os.path.join(
    SRC, "files/etc/uci-defaults/99-pt1570-r10-leds")),
    "99-pt1570-r10-leds 未进镜像（官方 01_leds + DTS 已覆盖）")
check(not os.path.exists(os.path.join(
    SRC, "files/etc/init.d/pt1570-usb-vbus")),
    "pt1570-usb-vbus 未进镜像（官方 DTS usb-vbus-gpios 已覆盖）")

# 14) PON OMCI nvmem 扩展（吸收 crysister 实现）。
pon_dir = os.path.join(
    SRC, "target/linux/taurus/files-6.18/drivers/net/ethernet/"
         "realtek/rtl9617c/pon")
pon_h = read(os.path.join(pon_dir, "pon.h"))
pon_main = read(os.path.join(pon_dir, "pon_main.c"))
dts_txt = read(os.path.join(
    SRC, "target/linux/taurus/dts/rtl9617c-pt1570-r10-4ge.dts"))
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

# 15) 上游 feeds.conf.default 拼写修正（显式 SHA 回退时的兼容层）。
check("crysister/rtl9617c-packages.git" in feeds,
      "feed URL corrected to crysister/rtl9617c-packages.git")
check("cryster/rtl9617c-packages.git" not in feeds,
      "upstream typo cryster/... not present")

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
        "CONFIG_PACKAGE_wpad-openssl=y",
        "CONFIG_PACKAGE_hostapd-common=y",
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

# 16) 无私有驱动资产、apk 公钥齐备。
check(not os.path.exists(os.path.join(SRC, "board/wifi/rtl_ax_ap")),
      "no private rtl_ax_ap source in tree")
assets_keys = os.path.join(ROOT, "scripts/apk-keys")
for key in ("openwrt-snapshots.pem", "immortalwrt-25.12.pem",
            "openwrt-25.12.pem"):
    kp = os.path.join(assets_keys, key)
    check(os.path.isfile(kp) and os.path.getsize(kp) > 100,
          "apk key asset %s present" % key)
    ktext = read(kp)
    check("-----BEGIN PUBLIC KEY-----" in ktext
          and "-----END PUBLIC KEY-----" in ktext,
          "apk key asset %s is valid PEM" % key)

if errors:
    print("\n%d assertion(s) FAILED:" % len(errors), file=sys.stderr)
    for e in errors:
        print("  - " + e, file=sys.stderr)
    sys.exit(1)
print("\nALL ASSERTIONS PASSED")
