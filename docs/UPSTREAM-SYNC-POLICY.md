# PT15xx 上游同步策略（2026-11-29 起：滚动最新）

## 策略

两块板（PT1570-H10-CU、PT1570-R10）**不再锁定任何 OpenWrt 提交**：
`.github/workflows/build-ont-openwrt-xxmesh.yml` 默认 `source_ref` 为空，clone 由
`scripts/wf-clone-source.sh` 使用 `git fetch --depth=1 origin "$REF"` + `FETCH_HEAD`
执行，**每次编译都拉取 `lyq1996/rtl9617c-openwrt@refactor` 最新 HEAD**。
仅在需要复现/回退时，手动在 workflow 输入里填 40 位 SHA 覆盖；正式编译默认不填。
`immortalwrt-xxmesh` 变体同理，由 `scripts/build-variants.sh` 指定 `master` 滚动 HEAD 与
上游仓库 URL，统一复用 `scripts/wf-clone-source.sh` 拉取。两条基线均默认集成 xxmesh。

U-Boot 仍独立跟踪 `lyq1996/rtl9617c-uboot@main` 并保留固定 ref（涉及 BL2/BL31 与
设备专用 stock，不能随 HEAD 漂移），仅在真实有新提交且验证通过后更新。固定点唯一
事实源在 `scripts/uboot-pin.sh` 的 `UBOOT_REF_DEFAULT`；workflow 输入的 `uboot_ref`
留空即取该值，workflow 本身不再内联 40 位 SHA（`check-upstream.py` 会检查）。

PON/LuCI feed（`crysister/rtl9617c-packages@main`）同样不锁 SHA，随 `feeds update -a`
滚动。源码与 feed 都滚动时，靠 `scripts/wf-verify-source.sh`、
`scripts/wf-configure.sh`、`scripts/wf-verify-image.sh` 与 `scripts/board-verify.py` 的硬断言兜底：
DTS/2.5G 架构防回退、包闭包、双公钥/双镜像源、时区/NTP、LuCI 首页、FIT/UBI 布局。
任一断言失败即终止，不允许「跳过断言换固件」。

## 固定点 / 滚动点

| 项目 | 位置 | 当前策略 |
|---|---|---|
| 两板 OpenWrt 源码（openwrt-xxmesh） | `scripts/build-variants.sh` + `scripts/wf-clone-source.sh` | **滚动** `refactor` HEAD；`source_ref` 可临时覆盖 |
| 两板 ImmortalWrt 源码（immortalwrt-xxmesh） | `scripts/build-variants.sh` + `scripts/wf-clone-source.sh` | **滚动** `master` HEAD；`source_ref` 可临时覆盖 |
| XXMesh 组件 | `scripts/wf-add-xxmesh.sh` | **滚动** `main` HEAD；`xxmesh_ref` 可临时覆盖 |
| PON/LuCI feed | `scripts/diy-part1.sh` + `scripts/wf-feeds-update.sh` | 滚动 `main`，不锁 SHA |
| kenzok8 feed（Argon 主题） | `scripts/diy-part1.sh` | **滚动** `master` HEAD，不锁 SHA |
| U-Boot | `scripts/uboot-pin.sh` 的 `UBOOT_REF_DEFAULT` | 固定 `ab92a00e42b2629717320bcbdeffb79d8e96dc2d`（2026-12-23 main HEAD）；`uboot_ref` 输入留空取该值 |

## 两机型统一项（2026-11-29；2026-12-08 移除 PT1500-H10）

`scripts/apply-common-system.sh` 在两板 apply/configure 之后统一注入：

- 时区 `Asia/Shanghai`（`<+08>-8`），NTP `cn.ntp.org.cn` + `ntp.fudan.edu.cn`
- 三公钥 `openwrt-snapshots.pem` + `immortalwrt-25.12.pem` + `openwrt-25.12.pem`，
  唯一副本在 `scripts/apk-keys/`，由 `apply-common-system.sh` 注入，不再逐板存放
- 国内双镜像源：北大 ImmortalWrt 25.12-SNAPSHOT ×5 + 清华 OpenWrt 25.12.0 releases ×5，
  架构统一 `aarch64_cortex-a53`（与上游 `CPU_TYPE=cortex-a53` 一致）
- LuCI 首页：CPU/PON 温度、型号括号内的网口类别 / CPU 频率 / CPU 占用；
  资产唯一副本在 `scripts/files-common/`
- **两机型默认 LAN 统一 `192.168.1.1/24`**（2026-12-04 用户指定改回默认）：
  编译期由 `apply-common-system.sh` 改 `config_generate` 的出厂默认 IP；
  已刷机/保留配置升级的用户由首启 `uci-defaults/98-pt15xx-lan-dhcp` 把历史的
  `192.168.2.1` / `192.168.18.1` 迁移过来
- WiFi 默认：R10 `PT1570-R10-5G` / `PT1570-R10-2.4G`，H10-CU
  `PT1570-H10-CU-5G` / `PT1570-H10-CU-2.4G`；两套默认均为开放网络
  （`option encryption 'none'`，无 `option key`），其余射频参数不变
- 上游 U-Boot（`lyq1996/rtl9617c-uboot@main`，pin `ab92a00e42b2`）的 factory
  卷尺寸**按机型区分**：友华两板（PT1570-R10 / PT1570-H10-CU）
  defconfig `CONFIG_RTK_FACTORY_SIZE=0x10000`，即 **64 KiB**；天邑 TYFZA1 为
  `0x800000`，即 **8 MiB**（见 `lyq1996/rtl9617c-factory` README 机型表）。
  旧文档里笼统写的 8 MiB 属于天邑/旧设备实测值，不可套用到友华两板
- 首启 `uci-defaults/98-pt15xx-lan-dhcp` 显式启用 dnsmasq `dhcpv4='server'`
  （上游默认不设该项会导致 67 端口不监听）
- 软件选择：两板共用 `scripts/Config-common.txt`（单一事实源）；默认 QoS v2 + `tc-tiny`，
  QoS v1 因 `CONFLICTS` 必须关闭

## 上游更新时的标准流程

1. `bash scripts/ci-lint.sh`：离线护栏（脚本/YAML 语法、选择器与数据表自测、脚本引用完整性）。
2. `python3 scripts/check-upstream.py`：确认两条固件基线/xxmesh/kenzok8 处于滚动模式、U-Boot 固定 ref 跟上 HEAD（已覆盖全部上游）。
3. 直接跑 `board=all`、`test_only=true`：两板最新源码 + 最新 feed 全量断言。
4. 全部 job success 且日志出现 `ALL ASSERTIONS PASSED` 后，再跑
   `test_only=false`（按需 `create_release=true`）正式编译。
5. release / BUILD_INFO 里用 `$SOURCE_HASH` 记录本轮实际源码 SHA，便于回溯。
6. 实机回归：R10/CU 看 WiFi 双卡枚举、hostapd、5G/2.4G、多 SSID；H10-CU 另看 2.5G link、
   PON 注册、面板灯、WAN/VLAN 1101、APK 源；两板都看首页温度/CPU 使用率与
   `uci show system.ntp.server`。

## 兼容层原则

- 两板共用资产只留一份：公钥在 `scripts/apk-keys/`、LuCI 首页与首启脚本在
  `scripts/files-common/`、配置在 `scripts/Config-common.txt`、无线模板在
  `scripts/wireless.tpl`；板级差异只在 `scripts/board-variants.sh` 参数与
  `board-apply.sh` / `board-verify.py` 的板级分支。
- H10-CU 的 PON/LuCI 资产来自 `crysister/rtl9617c-packages` feed；
  `board-apply.sh` 同时搜索源码树与 `feeds/rtl9617c/`。
- H10-CU 的 P6 驱动标记 `ni_te_flow.c` / `ni_p6.c` 二选一；上游再改名时只改这一处。
- IPTV v2 中文界面使用上游 `luci-i18n-rtl9617c-iptv-v2-zh-cn`（`po/zh_Hans` 经 `po2lmo` 生成 `.lmo`）；本仓不再覆盖上游 4 JS + `menu.json`，也不添加额外翻译。
- 缓存键按「变体 + 工具链定义文件指纹」分桶（`scripts/wb-cache.sh key`），两板共享同一份工具链 / build / ccache 缓存；上游新增内核/驱动补丁不会令缓存失效，GCC/binutils/musl/kernel-headers 升级才触发工具链重建。build 键确定性不带 run_id（命中即不再上传），ccache 每轮增长、每变体只保留最新一份；`dl` 全仓共享每周一份，`Prune stale caches` 控制总量在 10 GiB 配额内；不要手工混用不同基线的 build_dir/staging_dir。

## 禁止事项

- 不要把某块板单独留在很旧的基线（除非有明确实机阻断原因并记录在此文件）。
- 不要在 `test_only` 失败时直接改默认值或关掉断言。
- 不要用私有 `rtl_ax_ap` 驱动替代主线 `rtw89`。
- 不要同时选择 QoS v1 与 v2（`CONFLICTS`）。

