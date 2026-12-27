# PT1570 云编译资产仓库

本仓库只存**编译资产与 CI workflow**，不存 OpenWrt 源码。实际固件由 GitHub Actions 拉取上游源码后，在编译期注入本仓库的板级文件、脚本与配置。

维护范围：**PT1570-R10**（4×GE）、**PT1570-H10-CU**（联通 1×2.5GE + 3×GE）。PT1500-H10 光猫已不在维护范围内，其板级资产与 workflow 入口已移除（历史记录见 [`docs/PROJECT-HISTORY-20261117.md`](docs/PROJECT-HISTORY-20261117.md)）。

当前源码基线：`lyq1996/rtl9617c-openwrt@refactor` 滚动 HEAD（不锁 SHA）；QoS v2 / IPTV v2 由 `crysister/rtl9617c-packages` feed 滚动跟踪。IPTV v2 全中文界面采用上游 `luci-i18n-rtl9617c-iptv-v2-zh-cn`（`po/zh_Hans` → `.lmo`），本仓不覆盖上游 JS / `menu.json`。同步策略见 [`docs/UPSTREAM-SYNC-POLICY.md`](docs/UPSTREAM-SYNC-POLICY.md)。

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

## 目录约定

```
.github/workflows/
  build-ont-unified.yml       固件唯一入口（select + 两板构建 job）
  build-uboot-youhua.yml      U-Boot 入口
  tools-regtool.yml           诊断工具 regtool 独立入口（仅 artifact）
boards/pt1570-r10/            R10 的 Config / scripts / files/etc/config/wireless
boards/pt1570-h10-cu/         H10-CU 的 Config / scripts / files/etc/config/wireless
scripts/files-common/         两机型共用的 LuCI 首页与 uci-defaults 基线（单一事实源）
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

感谢 **lyq1996** 提供并持续维护 RTL9617C OpenWrt / U-Boot 主线；感谢 **crysister** 维护 rtl9617c packages feed、PON/LuCI 与 QoS v2；感谢 **oenhu** 贡献 QoS v2 r10 的 OAF 括号解析修复；同时感谢 OpenWrt / ImmortalWrt 社区。没有这些上游工作，本项目两机型固件无法成型。

## 资产归属规则

1. 两板资产统一放在 `boards/<board>/`；新增机型沿用同构目录，不再在仓库根目录新增机型专属 Config / scripts / overlay。
2. R10 与 H10-CU 走主线 `rtw89`：只注入 DTS、device mk、wireless 配置与 AP firmware，不再注入私有 `rtl_ax_ap` 驱动源码。
3. 机型差异不合并：DTS、LED GPIO、2.5G PHY、校准表、profile 名、SSID 一律按机型独立。
4. 先护栏后编译：资产改动先跑 `test_only`；`boards/<board>/scripts/verify.py`、workflow 内断言与上游 defconfig 检查全部通过后才允许正式编译。
5. 发布必须实机验证：实验固件刷机前先进 U-Boot Web Failsafe 备份 `factory`，观察温度并抓 `dmesg | grep -i rtw89` 复核。
6. U-Boot 不保存上游板级副本：只保留每机唯一的 stock 与灯表护栏；stock 摘要直接读上游 board json。
7. 软件源公钥只存 `scripts/apk-keys/` 一份（`openwrt-snapshots.pem`、`immortalwrt-25.12.pem`、`openwrt-25.12.pem`），由编译期注入两板 rootfs；不再在 `boards/*/files/etc/apk/keys/` 存副本。
8. 共性文件只保留单一事实源：LuCI 首页 `10_system.js` / `luci.rtl9617c-system` 与首启 uci-defaults 只在 `scripts/files-common/`；IPTV v2 中文走上游 `luci-i18n-rtl9617c-iptv-v2-zh-cn`，不覆盖上游 JS / `menu.json`。`boards/<board>/` 仅放本板差异，避免同一文件多处定义后漂移。

## 历史

完整演进时间线、根因分析与上游对照见 [`docs/PROJECT-HISTORY-20261117.md`](docs/PROJECT-HISTORY-20261117.md)。
已被取代的旧 workflow / 资产可从备份 tag 恢复：
`backup/pre-single-entry-20261125`、`backup/pre-uboot-unify-20261125`、`backup/pre-legacy-wf-removal-20261125`、`backup/pre-consolidation-main-20261125`。
