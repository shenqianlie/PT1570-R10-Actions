#!/bin/bash
# 构建变体配置表（单一事实源）——参照 P3TERX/Actions-OpenWrt 的集中 env 约定。
#
# 新增一条固件基线只需在此增加一个 case 分支，并按需补充：
#   scripts/config-<variant>.txt        额外 .config 片段
#   scripts/config-assert-<variant>.txt 额外 .config 硬断言（每行一个符号=值）
#   scripts/packages-<variant>.txt      defconfig 后必须存在的包清单
#   scripts/wf-verify-<variant>.sh      镜像额外断言（可选）
#
# 用法：source scripts/build-variants.sh && variant_load <standard|xxmesh>
# 输出变量：
#   VARIANT_NAME / VARIANT_DESC
#   VARIANT_DEFAULT_REF / VARIANT_CLONE_SH / VARIANT_CLONE_REPO
#   VARIANT_CONFIG_EXTRA / VARIANT_CONFIG_ASSERT / VARIANT_PACKAGES_FILE
#   VARIANT_ADD_XXMESH / VARIANT_VERIFY_IMAGE_EXTRA
#   VARIANT_RELEASE_BASE / VARIANT_RELEASE_NOTE
variant_load() {
  case "${1:-standard}" in
    standard)
      VARIANT_NAME='standard'
      VARIANT_DESC='lyq1996/rtl9617c-openwrt@refactor'
      VARIANT_DEFAULT_REF='refactor'
      VARIANT_CLONE_SH='wf-clone-source.sh'
      VARIANT_CLONE_REPO='https://github.com/lyq1996/rtl9617c-openwrt.git'
      VARIANT_CONFIG_EXTRA=''
      VARIANT_CONFIG_ASSERT=''
      VARIANT_PACKAGES_FILE='scripts/packages-required.txt'
      VARIANT_ADD_XXMESH='0'
      VARIANT_VERIFY_IMAGE_EXTRA=''
      VARIANT_RELEASE_BASE='Source ${SOURCE_REF_INPUT} @ ${SOURCE_HASH}.'
      VARIANT_RELEASE_NOTE='保留的个性化项：Config.txt 软件基线、预置 wireless（型号+频段 SSID / 开放网络）、三把 apk 公钥、时区/NTP 与首页统一化。'
      ;;
    xxmesh)
      VARIANT_NAME='xxmesh'
      VARIANT_DESC='crysister/rtl9617c-immortalwrt@master + xxxpush/xxmesh@main'
      VARIANT_DEFAULT_REF='master'
      VARIANT_CLONE_SH='wf-clone-source.sh'
      VARIANT_CLONE_REPO='https://github.com/crysister/rtl9617c-immortalwrt.git'
      VARIANT_CONFIG_EXTRA='scripts/config-xxmesh.txt'
      VARIANT_CONFIG_ASSERT='scripts/config-assert-xxmesh.txt'
      VARIANT_PACKAGES_FILE='scripts/packages-required.txt scripts/packages-xxmesh.txt'
      VARIANT_ADD_XXMESH='1'
      VARIANT_VERIFY_IMAGE_EXTRA='scripts/wf-verify-xxmesh.sh'
      VARIANT_RELEASE_BASE='Base: crysister/rtl9617c-immortalwrt (${SOURCE_REF_INPUT} @ ${SOURCE_HASH}).'
      VARIANT_RELEASE_NOTE='XXMesh: xxxpush/xxmesh (${XXMESH_REF_INPUT} @ ${XXMESH_HASH}) — zmeshd + zmeshd-ir + zmesh-ctl + luci-app-zmesh + luci-i18n-zmesh-zh-cn，默认 enabled=0，不改预置 Wi-Fi。其余个性化项与 standard 一致：Config.txt 软件基线、预置 wireless（型号+频段 SSID / 开放网络）、三把 apk 公钥、时区/NTP、首页统一化、Argon/IPTV v2/QoS v2 与国内双镜像源。'
      ;;
    *)
      echo "::error::unknown build variant: $1" >&2
      return 1
      ;;
  esac
}
