#!/bin/bash
# defconfig + 强制包清单 + 配置层硬断言；输出 Config-final.txt 供 test_only 上传。
# 从原两条 workflow 的 Configure 步骤抽出，包清单改为数据文件驱动。
# 用法：bash "$GITHUB_WORKSPACE/scripts/wf-configure.sh" /mnt/build_wrt
set -e
ROOT="${1:-/mnt/build_wrt}"
WS="${GITHUB_WORKSPACE:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$ROOT"

CFG_SOURCES=("$CONFIG_FILE")
for extra in $VARIANT_CONFIG_EXTRA; do
  CFG_SOURCES+=("$WS/$extra")
done

apply_config_sources() {
  # 容忍 CRLF 数据文件：统一转 LF 再写入，避免 `=y\r` 让 kconfig/grep 失配。
  sed 's/\r$//' "${CFG_SOURCES[@]}" >> .config
  echo "CONFIG_TARGET_taurus_generic_DEVICE_${PROFILE}=y" >> .config
}

echo "STEP: defconfig (pass 1 / 2)"
rm -f .config
apply_config_sources
sed -i 's|^CONFIG_PACKAGE_uboot-envtools=y|# CONFIG_PACKAGE_uboot-envtools is not set|' .config
make defconfig

echo "STEP: defconfig (pass 2 / 2)"
apply_config_sources
make defconfig

echo "STEP: re-assert required packages"
PKGS=()
for pf in $VARIANT_PACKAGES_FILE; do
  while IFS= read -r sym; do
    sym="${sym%$'\r'}"
    sym="${sym%%#*}"
    [ -n "$sym" ] && PKGS+=("$sym")
  done < "$WS/$pf"
done
for sym in "${PKGS[@]}"; do
  if ! grep -q "^CONFIG_PACKAGE_${sym}=y$" .config; then
    sed -i "/^# CONFIG_PACKAGE_${sym} is not set$/d; /^CONFIG_PACKAGE_${sym}=/d" .config
    echo "CONFIG_PACKAGE_${sym}=y" >> .config
    echo "  re-asserted $sym"
  fi
done
make defconfig

echo "STEP: assert profile + required packages"
grep -q "^CONFIG_TARGET_taurus_generic_DEVICE_${PROFILE}=y$" .config \
  || { echo "ERROR: profile $PROFILE not enabled" >&2; exit 1; }
for sym in "${PKGS[@]}"; do
  if ! grep -q "^CONFIG_PACKAGE_${sym}=y$" .config; then
    echo "ERROR: $sym dropped after defconfig" >&2
    # 诊断：符号在 .config 的现状、Kconfig 里的 depends 块、以及冲突的
    # hostapd/wpad/supplicant provider，避免下次还要靠猜。
    echo "--- .config lines mentioning ${sym} ---" >&2
    grep -n "${sym}" .config | head -n 10 >&2 || true
    echo "--- tmp/.config-package.in: config PACKAGE_${sym} ---" >&2
    awk -v s="config PACKAGE_${sym}" '
      $0 == s { p = 1; print; next }
      p && /^$/ { exit }
      p { print }
    ' tmp/.config-package.in >&2 || true
    echo "--- selected hostapd/wpad/supplicant packages in .config ---" >&2
    grep -nE '^CONFIG_PACKAGE_(hostapd|wpad|supplicant)' .config >&2 || true
    echo "--- tail of .config ---" >&2
    tail -n 15 .config >&2 || true
    exit 1
  fi
  echo "  OK   $sym"
done

echo "STEP: assert common baseline"
grep -q '^CONFIG_PACKAGE_luci-app-rtl9617c-qos=y$' .config \
  && { echo "ERROR: QoS v1 与 v2 CONFLICTS，必须关闭 v1" >&2; exit 1; } || true
grep -q "zonename='Asia/Shanghai'" package/base-files/files/bin/config_generate \
  || { echo "ERROR: 时区未统一为 Asia/Shanghai" >&2; exit 1; }
grep -q "system.ntp.server='cn.ntp.org.cn'" package/base-files/files/bin/config_generate \
  || { echo "ERROR: NTP 缺 cn.ntp.org.cn" >&2; exit 1; }
grep -q "system.ntp.server='ntp.fudan.edu.cn'" package/base-files/files/bin/config_generate \
  || { echo "ERROR: NTP 缺 ntp.fudan.edu.cn" >&2; exit 1; }
echo "  OK   统一基线：QoS v2 + 上海时区 + 双 NTP"
grep -q '^# CONFIG_PACKAGE_uboot-envtools is not set$' .config \
  || { echo "ERROR: uboot-envtools must be off" >&2; exit 1; }
grep -qE '^CONFIG_PACKAGE_.*rtl.ax.ap.*=y$' .config \
  && { echo "ERROR: private rtl_ax_ap selected" >&2; exit 1; } || true
grep -q '^CONFIG_UIMAGE_FIT_BLK=y$' target/linux/taurus/config-6.18 \
  || { echo "ERROR: CONFIG_UIMAGE_FIT_BLK missing" >&2; exit 1; }

for af in $VARIANT_CONFIG_ASSERT; do
  while IFS= read -r line; do
    line="${line%$'\r'}"
    case "$line" in ''|'#'*) continue ;; esac
    grep -q "^$line$" .config \
      || { echo "ERROR: .config missing $line" >&2; exit 1; }
    echo "  OK   $line"
  done < "$WS/$af"
done

cp .config "$WS/Config-final.txt"
echo "  OK   config 断言全部通过 -> Config-final.txt"
