#!/bin/bash
# 两机型共用：安装 OpenWrt 编译依赖。
# 2026-11-30：GitHub runner 的 ubuntu apt 源偶发 503 / Connection failed
# （run 46425425932 的 H10 job 因此失败），改为重试 + 清华镜像兜底。
set -e

PKGS="asciidoc autoconf automake autopoint binutils bison build-essential \
  bzip2 ccache clang clang-18 cmake cpio curl device-tree-compiler flex gawk \
  gettext git g++-multilib gcc-multilib gperf help2man intltool \
  libelf-dev libglib2.0-dev libgmp3-dev libltdl-dev libmpc-dev \
  libmpfr-dev libncurses-dev libpython3-dev libreadline-dev libssl-dev \
  libtool libyaml-dev lld lld-18 llvm llvm-18 ninja-build p7zip-full patch pkgconf \
  python3 python3-docutils python3-pip python3-ply python3-pyelftools \
  qemu-utils re2c rsync scons squashfs-tools subversion swig texinfo \
  uglifyjs unzip wget xmlto xxd zlib1g-dev zstd"

APT_OPTS="-o Acquire::Retries=5 -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30"

install_once() {
  sudo apt-get update -yqq || return 1
  sudo apt-get install -y --no-install-recommends $APT_OPTS $PKGS
}

if ! install_once; then
  echo "::warning::默认 apt 源失败，切换清华镜像重试"
  for f in /etc/apt/sources.list /etc/apt/sources.list.d/ubuntu.sources; do
    [ -f "$f" ] || continue
    sudo sed -i \
      -e 's|http://archive.ubuntu.com/ubuntu|https://mirrors.tuna.tsinghua.edu.cn/ubuntu|g' \
      -e 's|http://security.ubuntu.com/ubuntu|https://mirrors.tuna.tsinghua.edu.cn/ubuntu|g' \
      -e 's|http://us-west-2.ec2.archive.ubuntu.com/ubuntu|https://mirrors.tuna.tsinghua.edu.cn/ubuntu|g' \
      -e 's|https://security.ubuntu.com/ubuntu|https://mirrors.tuna.tsinghua.edu.cn/ubuntu|g' \
      "$f"
  done
  install_once
fi

if command -v rustup >/dev/null 2>&1; then
  rustup target add aarch64-unknown-linux-musl
  rustup target list --installed
else
  echo "::error::runner 缺 rustup，无法补 aarch64-unknown-linux-musl std" >&2
  exit 1
fi
echo "  OK   编译依赖安装完成（两机型共用）"
