# PT1570 云编译资产仓库

本仓库只存**编译资产与 CI workflow**，不存 OpenWrt 源码。实际固件由 GitHub Actions 拉取上游源码后，在编译期注入本仓库的板级文件、脚本与配置。

CI 结构参照 [P3TERX/Actions-OpenWrt](https://github.com/P3TERX/Actions-OpenWrt)：**集中 env 参数 + `diy-part1.sh`（feeds 更新前）/ `diy-part2.sh`（feeds 安装后）两段钩子 + 单一构建核心 workflow**，配置、包清单、断言与流程分离，改一处即可生效。

维护范围：**PT1570-R10**（4×GE）、**PT1570-H10-CU**（联通 1×2.5GE + 3×GE）。PT1500-H10 光猫已不在维护范围内（历史记录见 [`docs/PROJECT-HISTORY-20261117.md`](docs/PROJECT-HISTORY-20261117.md)）。

两条固件基线**均集成 xxmesh**（`xxxpush/xxmesh@main`，zmesh 默认 `enabled=0`，不接管预置 Wi-Fi）：`openwrt-xxmesh` = `lyq1996/rtl9617c-openwrt@refactor` 滚动 HEAD + xxmesh；`immortalwrt-xxmesh` = `crysister/rtl9617c-immortalwrt@master` 滚动 HEAD + xxmesh。QoS v2 / IPTV v2 由 `crysister/rtl9617c-packages` feed 滚动跟踪。同步策略见 [`docs/UPSTREAM-SYNC-POLICY.md`](docs/UPSTREAM-SYNC-POLICY.md)。

## 构建通道

仓库有 **6 个 workflow 文件**：4 条 `workflow_dispatch` 入口（3 条构建 + 1 条工具）+ 1 条 `workflow_call` 构建核心 + 1 条离线 lint 护栏。

| Workflow | 角色 | 说明 |
|---|---|---|
| `build-ont-core.yml` | **固件构建核心**（`workflow_call`） | 唯一固件构建实现；按 `variant` 从配置表读参数，不直接在 Actions 页面运行 |
| `build-ont-openwrt-xxmesh.yml` | 固件入口：`openwrt-xxmesh` | 调用 core，OpenWrt 基线 + xxmesh；暴露 `xxmesh_ref` |
| `build-ont-immortalwrt-xxmesh.yml` | 固件入口：`immortalwrt-xxmesh` | 调用 core，ImmortalWrt 基线 + xxmesh；暴露 `xxmesh_ref` |
| `build-uboot-youhua.yml` | U-Boot 独立入口 | `board=both` 一次构建 R10 / H10-CU 两块板 |
| `tools-regtool.yml` | 诊断工具入口 | 仅 artifact |
| `ci-lint.yml` | 离线护栏（push / PR / 手动） | `scripts/ci-lint.sh`：语法、YAML、行尾 LF、选择器/数据表自测；主分支顺带核对上游策略（不阻塞 PR） |

两条固件入口的 `board` 选项相同：

- `all`：两板全选
- `pt1570-r10+pt1570-h10-cu`：双板
- 单板值：`pt1570-r10`、`pt1570-h10-cu`

`select` job 通过 `scripts/ci-select-boards.sh` 去重并展开为 matrix，两板各自独立 artifact 与 release tag。

常用输入：

- `source_ref`：留空即拉当前 `variant` 的默认滚动 HEAD；填分支或 40 位 SHA 仅用于复现/回退。
- `xxmesh_ref`（两条固件入口）：留空拉 `xxxpush/xxmesh@main` HEAD；可填 ref 或 SHA。
- `test_only`：默认 `true`，只跑注入、defconfig、静态护栏并上传 `Config-final.txt`；正式出包须置 `false`。
- `create_release`：正式构建后发布 Release。

## 修改速查表

日常改固件**不需要编辑任何 workflow**，按改动类型改对应文件即可：

| 想改什么 | 改哪里 |
|---|---|
| 预装软件包 / `.config` 基线 | `scripts/Config-common.txt` + `scripts/packages-required.txt` |
| 新增/调整构建变体（基线、clone 脚本、额外配置/包/断言） | `scripts/build-variants.sh` + 对应 `scripts/config-*.txt`、`packages-*.txt`、`wf-verify-*.sh` |
| 新增板型 | `scripts/board-variants.sh` 登记参数 + `scripts/board-apply.sh` / `board-verify.py` 补板级分支 |
| 板级 DTS / LED / wireless / 包卫生 | `scripts/board-apply.sh`、`scripts/board-verify.py`、`scripts/wireless.tpl` |
| feeds 源与 feeds 阶段修复 | `scripts/diy-part1.sh`（更新前）、`scripts/wf-feeds.sh`（更新后） |
| 时区、NTP、apk 公钥、镜像源、首页、LAN/DHCP 首启 | `scripts/apply-common-system.sh`、`scripts/files-common/`、`scripts/apk-keys/` |
| 源码基线硬断言（rtw89 补丁、WiFi 默认） | `scripts/wf-verify-source.sh` |
| defconfig / 强制包 / 配置断言 | `scripts/wf-configure.sh` + `scripts/config-assert-*.txt` |
| 镜像内容断言 | `scripts/wf-verify-image.sh`（公共+板级）、`scripts/wf-verify-xxmesh.sh`（变体） |
| 缓存键与编译并行度 | `scripts/wb-cache.sh` |
| Release 正文文案 | `scripts/build-variants.sh` 中的 `VARIANT_RELEASE_*` |

改完后本地先跑 `bash scripts/ci-lint.sh`（秒级离线护栏：`bash -n`、Python 语法、YAML、行尾 LF、选择器/数据表、脚本引用完整性），再跑 `test_only=true` 验证，最后 `test_only=false` 正式编译；完整流程见 [`docs/MAINTENANCE.md`](docs/MAINTENANCE.md)。

## 产物约定

产物保留上游原始镜像名并追加北京时间后缀：`<openwrt|immortalwrt>-taurus-generic-<profile>-squashfs-sysupgrade-<YYYYMMDD-HHMM>.itb`（如 `openwrt-taurus-generic-youhua_pt1570_r10_4ge-squashfs-sysupgrade-20261228-2115.itb`）。两条入口通过 `openwrt-` / `immortalwrt-` 前缀与构建时间区分；artifact 名与 Release tag 取同一去后缀 stem（`ARTIFACT_PREFIX`：产出固件后等于 stem；`test_only` 或构建早期失败时为确定性回退名 `<variant>-<board>-<BUILD_TS>`），诊断附件为 `<prefix>-{config,build-log}-<run>`；固件 SHA256 写入 Release 正文。构建时间后缀由 core 的 `select` job 统一生成一次，两板同批产物一致。发布后 `scripts/wf-release-ensure.sh` 校验资产完整性并把残留草稿自动转正，`scripts/wf-release-cleanup.sh` 按「同基线 + 同板型」家族只保留最新一份 Release 与 tag。

## 目录约定

```
.github/workflows/
  build-ont-core.yml          固件构建核心（workflow_call，唯一构建实现）
  build-ont-openwrt-xxmesh.yml       固件入口 openwrt-xxmesh（薄入口）
  build-ont-immortalwrt-xxmesh.yml   固件入口 immortalwrt-xxmesh（薄入口）
  build-uboot-youhua.yml      U-Boot 入口
  tools-regtool.yml           诊断工具 regtool 入口（仅 artifact）
  ci-lint.yml                 离线护栏（push / PR / 手动）
scripts/
  board-apply.sh              两板共用板级注入与硬断言（按 board-variants 分支）
  board-verify.sh / .py       两板共用板级静态断言（按 board-variants 分支）
  Config-common.txt           两板统一 .config 基线
  wireless.tpl                两板共用 wireless 模板（@WIFI_TAG@）
  board-variants.sh           板型参数表（单一事实源）
  build-variants.sh           变体配置表（单一事实源）
  ci-select-boards.sh         board 输入 -> matrix JSON
  ci-resolve-params.sh        板型 + 变体参数 -> GITHUB_ENV
  ci-lint.sh                  离线护栏主脚本（本地/CI 通用）
  diy-part1.sh                feeds 更新前钩子（P3TERX 约定）
  diy-part2.sh                feeds 安装后资产注入钩子（P3TERX 约定）
  wf-feeds-update.sh          diy-part1 + feeds update -a（带失败诊断）
  wf-feeds.sh                 feeds install + feed 修复与权限归一化
  wf-clone-source.sh          两变体共用 clone（仓库 URL 由 build-variants.sh 指定）
  wf-verify-source.sh         源码树 rtw89 补丁 / WiFi 默认断言
  wf-add-xxmesh.sh            xxmesh 包注入
  wf-configure.sh             defconfig + 强制包 + 配置断言
  wf-build-firmware.sh        make + 产物整理 + 镜像校验
  wf-verify-image.sh          镜像公共 + 板级断言（可对解包 rootfs 本地运行）
  wf-verify-xxmesh.sh         xxmesh 镜像断言
  wf-release-body.sh          Release 正文生成
  wf-install-deps.sh          编译依赖
  wb-cache.sh                 缓存 / 并行度 / 诊断 / 包闭包检查
  apply-common-system.sh      两机型公共基线注入
  check-upstream.py           上游滚动/固定 ref 策略核对（openwrt/immortalwrt/xxmesh/kenzok8/uboot）
  wf-release-ensure.sh        Release 资产校验 + 草稿自动转正
  wf-release-cleanup.sh       按 tag 家族清理被替代的旧 Release 与 tag
  uboot-pin.sh                U-Boot 上游固定点唯一事实源（UBOOT_REF_DEFAULT）
  uboot-select-boards.sh      U-Boot board 输入 -> matrix JSON
  uboot-clone.sh              按 pin 浅克隆上游 U-Boot
  uboot-resolve-board.sh      板级 profile（stock 摘要 / 灯表护栏 / tag 前缀）
  config-*.txt / packages-*.txt  变体配置片段与强制包清单
  files-common/               两机型共用 LuCI 首页与 uci-defaults（单一事实源）
  apk-keys/                   两机型共用 apk 公钥（唯一副本）
uboot/stocks/<board>/         设备专用原厂 mtd0 备份
uboot/tools/                  CU / R10 灯表静态护栏
docs/                         历史记录、同步策略与维护指南
```

## 上游与致谢

本仓库依赖以下上游项目，源码与版权归各上游作者所有：

| 项目 | 角色 | 链接 |
|---|---|---|
| [P3TERX/Actions-OpenWrt](https://github.com/P3TERX/Actions-OpenWrt) | CI 结构与脚本钩子规范参考（MIT） | https://github.com/P3TERX/Actions-OpenWrt |
| OpenWrt | 基础发行版与构建系统 | https://github.com/openwrt/openwrt |
| ImmortalWrt | 25.12 源与 apk 公钥/镜像参考 | https://github.com/immortalwrt/immortalwrt |
| `lyq1996/rtl9617c-openwrt` | `openwrt-xxmesh` 源码基线（refactor 分支，2.5G 正解架构、WFO/DeepQ 等） | https://github.com/lyq1996/rtl9617c-openwrt |
| `lyq1996/rtl9617c-uboot` | U-Boot / FIT 启动链来源 | https://github.com/lyq1996/rtl9617c-uboot |
| `crysister/rtl9617c-packages` | PON / LuCI / QoS feed，`feeds update -a` 滚动跟踪 | https://github.com/crysister/rtl9617c-packages |
| `crysister/luci-app-rtl9617c-qos-v2` | QoS v2（r10 修复 OAF 括号解析导致的启动 OOM） | https://github.com/crysister/luci-app-rtl9617c-qos-v2 |
| `crysister/rtl9617c-immortalwrt` | `immortalwrt-xxmesh` 变体源码基线（WFO ABI v3） | https://github.com/crysister/rtl9617c-immortalwrt |
| `xxxpush/xxmesh` | 两条固件基线共用的 zmesh / LuCI / 中文语言包 | https://github.com/xxxpush/xxmesh |

感谢 **lyq1996** 提供并持续维护 RTL9617C OpenWrt / U-Boot 主线；感谢 **crysister** 维护 rtl9617c packages feed、PON/LuCI 与 QoS v2；感谢 **oenhu** 贡献 QoS v2 r10 的 OAF 括号解析修复；感谢 **P3TERX** 的 Actions-OpenWrt 模板；同时感谢 OpenWrt / ImmortalWrt 社区。没有这些上游工作，本项目两机型固件无法成型。

## 资产归属规则

1. 两板共用资产集中在 `scripts/`：板型参数登记在 `scripts/board-variants.sh`，公共注入/断言写 `scripts/board-apply.sh`、`scripts/board-verify.py`，板级差异只保留 `case "$BOARD"` 分支与独立参数；不再维护 `boards/<board>/` 副本目录。
2. R10 与 H10-CU 走主线 `rtw89`：只注入 DTS、device mk、wireless 配置与 AP firmware，不再注入私有 `rtl_ax_ap` 驱动源码。
3. 机型差异不合并：DTS、LED GPIO、2.5G PHY、校准表、profile 名、SSID 一律按机型独立。
4. 先护栏后编译：资产改动先跑 `test_only`；`scripts/board-verify.sh`（内部 `board-verify.py`）、`scripts/wf-verify-*.sh` 与 defconfig 检查全部通过后才允许正式编译。
5. 发布必须实机验证：实验固件刷机前先进 U-Boot Web Failsafe 备份 `factory`，观察温度并抓 `dmesg | grep -i rtw89` 复核。
6. U-Boot 不保存上游板级副本：只保留每机唯一的 stock 与灯表护栏；stock 摘要直接读上游 board json。
7. 软件源公钥只存 `scripts/apk-keys/` 一份（`openwrt-snapshots.pem`、`immortalwrt-25.12.pem`、`openwrt-25.12.pem`），由编译期注入两板 rootfs。
8. 共性文件只保留单一事实源：LuCI 首页 `10_system.js` / `luci.rtl9617c-system` 与首启 uci-defaults 只在 `scripts/files-common/`；IPTV v2 中文走上游 `luci-i18n-rtl9617c-iptv-v2-zh-cn`，不覆盖上游 JS / `menu.json`；`Config-common.txt` 与 `wireless.tpl` 同样只有一份，避免同一文件多处定义后漂移。
9. CI 流程与配置分离：workflow 只编排阶段与调用脚本；板型、变体、包清单、断言均以数据表/独立脚本维护，禁止在 workflow 内新增大段内联逻辑。

## 历史

完整演进时间线、根因分析与上游对照见 [`docs/PROJECT-HISTORY-20261117.md`](docs/PROJECT-HISTORY-20261117.md)。
已被取代的旧 workflow / 资产可从备份 tag 恢复：
`backup/pre-single-entry-20261125`、`backup/pre-uboot-unify-20261125`、`backup/pre-legacy-wf-removal-20261125`、`backup/pre-consolidation-main-20261125`。

## 许可

本仓库自身的脚本、workflow 与文档以 [MIT License](LICENSE) 发布（Copyright (c) 2026 xcc360）；上游源码、固件与组件仍遵循各自上游许可。
