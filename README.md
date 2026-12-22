# PT1570 云编译资产仓库

本仓库只存**编译资产与 CI workflow**，不存 OpenWrt 源码。实际固件由 GitHub Actions 拉取上游源码后，在编译期注入本仓库的板级文件、脚本与配置。

维护范围：**PT1570-R10**（4×GE）、**PT1570-H10-CU**（联通 1×2.5GE + 3×GE）。PT1500-H10 光猫已不在维护范围内，其板级资产与 workflow 入口已移除（历史记录见 [`docs/PROJECT-HISTORY-20261117.md`](docs/PROJECT-HISTORY-20261117.md)）。

当前源码基线：`lyq1996/rtl9617c-openwrt@refactor` 滚动 HEAD（不锁 SHA）；QoS v2 由 `crysister/rtl9617c-packages` feed 的 `luci-app-rtl9617c-qos-v2` 子模块跟踪 main（r10+，已修复 OAF 括号解析导致的启动 OOM）。同步策略见 [`docs/UPSTREAM-SYNC-POLICY.md`](docs/UPSTREAM-SYNC-POLICY.md)。

## 构建通道

仓库有 **3 条 workflow**（2 条构建入口 + 1 条诊断工具入口）：

| Workflow | 角色 | 说明 |
|---|---|---|
| `build-ont-unified.yml` | 固件唯一 dispatch 入口 | 仅两板；`board` 可选单板或两板全选，matrix 并行 |
| `build-uboot-youhua.yml` | U-Boot 独立入口 | `board=both` 一次构建 R10 / H10-CU 两块板 |

`build-ont-unified.yml` 的 `board` 选项：

- `all`：两板全选
- `pt1570-r10+pt1570-h10-cu`：双板
- 单板值：`pt1570-r10`、`pt1570-h10-cu`

`select` job 会去重并展开为 matrix，两板各自独立 artifact 与 release tag。

常用输入：

- `source_ref`：留空即拉 `lyq1996/rtl9617c-openwrt@refactor` 最新 HEAD；填分支或 40 位 SHA 仅用于复现/回退。
- `test_only`：默认 `true`，只跑注入、defconfig、静态护栏并上传 `.config`；正式出包须置 `false`。
- `create_release`：正式构建后发布 Release。

U-Boot workflow 与固件入口分离：板型命名与 Release 语义不同，且 U-Boot stock 是设备专用备份。

## 产物约定

两板统一产出 `<board>-sysupgrade.itb`；artifact/release 只含 sysupgrade 固件，诊断附件单独命名 `<board>-sysupgrade-{config,build-log}-<run>`；固件 SHA256 写入 Release 正文。

## 面板灯与物理按键（2026-12-08 实机修正）

- **职责拆分**：两板按钮丝印均为「指示灯 / 无线」。指示灯键只做面板灯静默开关，无线键统一只做 Wi-Fi 开关（短按切换全部 radio）；不再互相触发，也不再启动 WPS PBC。
- **单一事实源**：`scripts/files-common/etc/rc.button/lights_toggle` 是两板共用的唯一灯控实现，恢复分支会重绑 WiFi/USB 灯并停掉 WPS 灯监控；`scripts/files-common/etc/init.d/pt1570-wifi-leds` 按频段绑定 AP netdev（`link/tx/rx=1`），替代本固件下恒暗的 `phyXradio`。Wi-Fi 键直接复用上游 `target/linux/rtl9617c/base-files/etc/rc.button/rfkill`（uci 切换 `wireless.*.disabled` + `wifi reload`），本仓库不再保存 WPS/Wi-Fi 键脚本副本。
- **R10（上游正确，用户提交）**：`gpio3:7 = KEY_LIGHTS_TOGGLE` 上报名为 `lights_toggle`（指示灯键），`gpio3:3 = KEY_RFKILL` 上报名为 `rfkill`（无线键），直接使用上游处理器；只注入共用的 `lights_toggle` 与 `pt1570-wifi-leds`。
- **H10-CU（上游 DTS 有误，构建时修正）**：上游把同样两颗键误写成 `KEY_WPS_BUTTON` / `KEY_WLAN`，事件名变成 `wps` / `wlan`。`scripts/patch-h10-cu-button-keys.py` 在构建时把键码改成与 R10 一致的 `KEY_LIGHTS_TOGGLE` / `KEY_RFKILL`（GPIO、有效电平不动），因此不再注入 `wps` / `wlan` 软链，两板事件名和处理器完全相同。
- 按键定义来源：[`lyq1996/rtl9617c-openwrt@refactor` 的 R10 DTS](https://github.com/lyq1996/rtl9617c-openwrt/blob/refactor/target/linux/rtl9617c/dts/rtl9617c-pt1570-r10-4ge.dts)（用户提交，正确）与 [H10-CU DTS](https://github.com/lyq1996/rtl9617c-openwrt/blob/refactor/target/linux/rtl9617c/dts/rtl9617c-pt1570-h10-cu.dts)（按键键码有误）；Wi-Fi 键实现来源：[上游 rfkill 处理器](https://github.com/lyq1996/rtl9617c-openwrt/blob/refactor/target/linux/rtl9617c/base-files/etc/rc.button/rfkill)；致谢见下方“上游与致谢”。

## 目录约定

```
.github/workflows/
  build-ont-unified.yml       固件唯一入口（select + rtw89 两个 job）
  build-uboot-youhua.yml      U-Boot 入口
  tools-regtool.yml           诊断工具 regtool 独立入口（仅 artifact）
boards/pt1570-r10/            R10 的 Config / scripts / files
boards/pt1570-h10-cu/         H10-CU 的 Config / scripts / files / firmware
scripts/files-common/         两机型共用的 LuCI / uci-defaults / 按键与 LED 脚本（单一事实源）
scripts/patches-shared/       两 rtw89 板共用补丁（140 iFEM TX power）
scripts/apk-keys/             两机型共用 apk 公钥（唯一副本）
uboot/stocks/<board>/         设备专用原厂 mtd0 备份
uboot/tools/                  CU / R10 灯表静态护栏
docs/                         历史记录与同步策略
```

## 上游与致谢

本仓库依赖以下上游项目，源码与版权归各上游作者所有：

| 项目 | 角色 | 链接 |
|---|---|---|
| OpenWrt | 基础发行版与构建系统 | https://github.com/openwrt/openwrt |
| ImmortalWrt | 25.12 源与 apk 公钥/镜像参考 | https://github.com/immortalwrt/immortalwrt |
| `lyq1996/rtl9617c-openwrt` | 两机型当前源码基线（refactor 分支，2.5G 正解架构、WFO/DeepQ 等） | https://github.com/lyq1996/rtl9617c-openwrt |
| `lyq1996/rtl9617c-uboot` | U-Boot / FIT 启动链来源 | https://github.com/lyq1996/rtl9617c-uboot |
| `crysister/rtl9617c-packages` | PON / LuCI / QoS feed，`feeds update -a` 滚动跟踪 | https://github.com/crysister/rtl9617c-packages |
| `crysister/luci-app-rtl9617c-qos-v2` | QoS v2（r10 修复 OAF 括号解析导致的启动 OOM） | https://github.com/crysister/luci-app-rtl9617c-qos-v2 |
| `crysister/rtl9617c-immortalwrt` | 2026-12-01 历史对照基线（新版 ucode 实验），当前不再使用 | https://github.com/crysister/rtl9617c-immortalwrt |

2026-12-06 上游 refactor HEAD 为 `70a945a997db`：其 mac80211 131 号补丁把 AP-FW TX power limit 表清位放到 `__rtw89_set_channel()`，R10 板级 DTS 也已由 [PR #13](https://github.com/lyq1996/rtl9617c-openwrt/pull/13) 合入上游。本仓库据此移除了补丁 140 中重复的 AP-start 重下发逻辑，只保留 RTL8192XB iFEM 的共性扩展。

感谢 **lyq1996** 提供并持续维护 RTL9617C OpenWrt / U-Boot 主线；感谢 **crysister** 维护 rtl9617c packages feed、PON/LuCI 与 QoS v2；感谢 **oenhu** 贡献 QoS v2 r10 的 OAF 括号解析修复；同时感谢 OpenWrt / ImmortalWrt 社区。没有这些上游工作，本项目两机型固件无法成型。

## 资产归属规则

1. 两板资产统一放在 `boards/<board>/`；新增机型沿用同构目录，不再在仓库根目录新增机型专属 Config / scripts / overlay。
2. R10 与 H10-CU 走主线 `rtw89`：只注入 DTS、device mk、wireless 配置与 AP firmware，不再注入私有 `rtl_ax_ap` 驱动源码。
3. 机型差异不合并：DTS、LED GPIO、2.5G PHY、校准表、profile 名、SSID 一律按机型独立。
4. 先护栏后编译：资产改动先跑 `test_only`；`boards/<board>/scripts/verify.py`、workflow 内断言与上游 defconfig 检查全部通过后才允许正式编译。
5. 发布必须实机验证：实验固件刷机前先进 U-Boot Web Failsafe 备份 `factory`，观察温度并抓 `dmesg | grep -i rtw89` 复核。
6. U-Boot 不保存上游板级副本：只保留每机唯一的 stock 与灯表护栏；stock 摘要直接读上游 board json。
7. 软件源公钥只存 `scripts/apk-keys/` 一份（`openwrt-snapshots.pem`、`immortalwrt-25.12.pem`、`openwrt-25.12.pem`），由编译期注入两板 rootfs；不再在 `boards/*/files/etc/apk/keys/` 存副本。
8. 共性文件只保留单一事实源：LuCI 首页 `10_system.js` / `luci.rtl9617c-system`、面板灯与按键脚本只在 `scripts/files-common/`；两板共用的 rtw89 追加补丁只在 `scripts/patches-shared/`。`boards/<board>/` 仅放本板差异，避免同一文件多处定义后漂移。

## 历史

完整演进时间线、根因分析与上游对照见 [`docs/PROJECT-HISTORY-20261117.md`](docs/PROJECT-HISTORY-20261117.md)。
已被取代的旧 workflow / 资产可从备份 tag 恢复：
`backup/pre-single-entry-20261125`、`backup/pre-uboot-unify-20261125`、`backup/pre-legacy-wf-removal-20261125`、`backup/pre-consolidation-main-20261125`。
