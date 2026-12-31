# 上游板级 DTS / 面板灯 / 按键状态与本地保留项

核对日期：2026-12-28。核对对象为两条固件基线与 U-Boot 上游的最新 HEAD：

| 上游 | ref | HEAD | 时间 |
|---|---|---|---|
| `lyq1996/rtl9617c-openwrt` | `refactor` | `c75fb22e34e8` | 2026-12-28 02:05 UTC |
| `crysister/rtl9617c-immortalwrt` | `master` | `d69e36250827` | 2026-12-27 20:18 UTC |
| `lyq1996/rtl9617c-uboot` | `main` | `ab92a00e42b2` | 2026-12-23 08:10 UTC |
| `lyq1996/rtl9617c-uboot` | 本仓库固定 | `ad056996854c` | 2026-11-22 11:21 UTC |

## 结论 1：板级 DTS、面板灯、按键已全部上游化，不需要再保留旧补丁

在两个上游 HEAD 上用本仓库的完整断言做干跑（含 `scripts/board-apply.sh`、`scripts/board-verify.sh`、`scripts/wf-verify-source.sh`）：

- PT1570-R10：89 项断言全通过；PT1570-H10-CU：80 项断言全通过；`wf-verify-source.sh` 全通过。
- 两上游的板级硬件文件**逐字节一致**：
  - `target/linux/taurus/dts/rtl9617c-pt1570-r10-4ge.dts`
  - `target/linux/taurus/dts/rtl9617c-pt1570-h10-cu.dts`
  - `target/linux/taurus/dts/rtl9617c-pt1570-h10.dtsi`
  - `base-files/etc/board.d/01_leds`
  - `base-files/etc/rc.button/rfkill`
  - `base-files/lib/upgrade/platform.sh`
  - 两者仅 `image/Makefile` 的内核压缩方式不同（refactor = `libdeflate-gzip`，immortalwrt = `gzip`）。
- rtw89 补丁栈在两上游也完全同名同套（100–139，含 `104`/`111`/`121`/`131`/`132`）。

上游已经覆盖的具体修复（均为本仓库过去自维护的 exp 变体内容）：

| 项目 | 上游现状 |
|---|---|
| R10 / H10-CU 板级 DTS + profile + `platform.sh` + `board.d/02_network` | 官方提供 `youhua_pt1570_r10_4ge` / `youhua_pt1570_h10_cu_2p5g`，H10 共享定义拆到 `rtl9617c-pt1570-h10.dtsi` |
| 面板灯 GPIO | DTS 中 `gpio_bank0` 11 盏灯逐脚到位（含电源灯 `LED_PWR_G` `default-state = "on"`、R10 `LED_USB1`、H10-CU `LED_WPS_G` 与 2.5G `LED_EPHY0`） |
| netdev 灯序 | `board.d/01_leds`：R10 按 MAC 反向 `lan1→LED_EPHY3 … lan4→LED_EPHY0`；H10-CU `lan1→LED_EPHY0`（2.5G 面板灯）等；WAN→`LED_PPP_G` |
| Wi-Fi 面板灯 | `LED_WLAN_5G` / `LED_WLAN_2G`（`led@8` active-low）位于 R10 `&pcie0_port`/`&pcie1_port`、H10-CU `&wifi5g`/`&wifi2g`；共享 dtsi 无重复 label |
| 物理按键 | `reset` = `gpio_bank0 8` (`KEY_RESTART`)、`led` = `gpio_bank3 7` (`KEY_LIGHTS_TOGGLE`)、`wifi` = `gpio_bank3 3` (`KEY_RFKILL`)；H10-CU 错误的 `KEY_WPS_BUTTON`/`KEY_WLAN` 已修正 |
| 按键处理脚本 | 上游 `rc.button/{reset,lights_toggle,rfkill}`，`rfkill` 为两板共用 Wi-Fi 开关；`board.d/04_wireless` 已设 `CN` |
| 其它历史 exp 修复 | PCIe PERST# / IRQ affinity、`rfe-type`（5G=54 / 2.4G=50）、XTAL 保留属性、`pe-atu-shadow` no-map、`realtek,wifi-wfo-radios = <2>`（ni_qm.c DT gate）、thermal deviation、`usb-vbus-gpios`、0x2000/0x3000 校准单元 |

**必须删除、不要再放进镜像的旧补丁/脚本**（当前仓库已删除并由断言禁止复活）：

- `rtl9617c-pt1570-r10-rtw89.dts` / `rtl9617c-pt1570-h10-cu-rtw89.dts` 及 `*_exp` profile / platform.sh 白名单 / board.d 注册
- `files/etc/uci-defaults/99-pt1570-r10-leds`、`files/etc/init.d/pt1570-usb-vbus`
- `files/etc/rc.button/wps`、`files/etc/rc.button/wlan` 兼容改名处理器
- 私有 `rtl_ax_ap` 驱动源码与 `kmod-rtl-ax-ap`

## 结论 2：仍必须保留的设置

1. **`scripts/Config-common.txt` 中的 `CONFIG_PACKAGE_kmod-gpio-button-hotplug=y`**：截至上游 HEAD，`target/linux/taurus/image/Makefile` 的 `DEVICE_PACKAGES` 仍未列该包，`config-6.18` 也没有 `CONFIG_KEYBOARD_GPIO`/`gpio-keys`。**删除会导致 reset / 指示灯 / Wi-Fi 三键全部失效**，所以这条必须留。
2. **`board-apply.sh` 中的 `wpad-mbedtls` 包卫生**：当前上游 `image/Makefile` 已不含 `wpad-mbedtls`，该 `sed` 现在是防御性 no-op；因本仓库 `Config.txt` 固定 `wpad-openssl`，保留以免将来上游回引入造成 PROVIDES/CONFLICTS。
3. **个性化资产（与上游板级无关，必须保留）**：三把 apk 公钥 `scripts/apk-keys/*.pem`、两板共用 `wireless.tpl` 预置（型号+频段 SSID / 开放网络 / ch36 HE160 + ch6 HE40）、`apply-common-system.sh`（时区/NTP/国内双镜像源/LuCI 首页）、`files-common/`（LAN/DHCP 首启、USB 自动挂载）、Config-common.txt 软件基线（Argon/IPTV v2/QoS v2/fullcone NAT/tailscale 等）、`config-xxmesh.txt` 与 `wf-add-xxmesh.sh`（`enabled=0`，不接管预置 Wi-Fi）。
4. **U-Boot 本地资产**：`uboot/stocks/<board>/stock-mtd0.bin.b64`（设备专用 2 MiB 原厂备份，上游只存 `stock_sha256` 不分发二进制）与 `uboot/tools/{verify_cu_leds,verify_r10_leds}.py`（面板灯顺序静态护栏）仍必须保留。两板的 `desc-2p5g.c` / `desc-4ge.c` 在固定 SHA `ad056996` 与上游 `main` `ab92a00e` **完全一致**，两份灯表护栏对两者均通过；`boards/*.json` 中的 `stock_sha256` 与 `bl33_budget` 也未变。

## U-Boot 固定 ref 已升级到 `ab92a00e`

2026-12-28 已把 `build-uboot-youhua.yml` 的 `uboot_ref` 从 `ad056996` 升到上游 `main` HEAD `ab92a00e42b2629717320bcbdeffb79d8e96dc2d`（`ad056996..ab92a00e` 共 20 个提交，均不改动 PT1570-H10-CU / PT1570-R10 灯表或按键，含自动启动前复查 reset 键、内置四口 GPHY 初始化、FM25G02D SPI-NAND ECC 修复等）。`stock_sha256` 与灯表未变，现有 stock 资产与护栏仍可直接复用；刷写 U-Boot 属高风险操作，需实际更新 bootloader 时建议先 `test_only=true` 干跑。
