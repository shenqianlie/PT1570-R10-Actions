#!/bin/bash
# U-Boot 上游固定点单一事实源（被 build-uboot-youhua.yml 与 check-upstream.py 读取）。
# 升级 U-Boot 时只改这里的 UBOOT_REF_DEFAULT；workflow 输入 uboot_ref 留空即使用本值。
UBOOT_REPO_SLUG='lyq1996/rtl9617c-uboot'
UBOOT_REPO_URL="https://github.com/${UBOOT_REPO_SLUG}.git"
UBOOT_BRANCH='main'
UBOOT_REF_DEFAULT='ab92a00e42b2629717320bcbdeffb79d8e96dc2d'
