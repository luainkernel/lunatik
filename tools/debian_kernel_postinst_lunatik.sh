#!/usr/bin/env bash
#
# SPDX-FileCopyrightText: (c) 2024-2026 jperon <cataclop@hotmail.com>
# SPDX-License-Identifier: MIT OR GPL-2.0-only

LUNATIK_DIR="/opt/lunatik"
XDP_DIR="/opt/xdp-tools"
KERNEL_RELEASE="$1"
KERNEL_VERSION=$(make -s -C "/usr/src/linux-headers-${KERNEL_RELEASE}" kernelversion | grep -o '^[0-9.]*\(-rc[0-9]*\)\?')
# kernel.org names x.y.0 linux-x.y, and x.y.0-rcN linux-x.y-rcN
[[ "${KERNEL_VERSION}" =~ ^([0-9]+\.[0-9]+)\.0(-rc[0-9]+)?$ ]] && KERNEL_VERSION="${BASH_REMATCH[1]}${BASH_REMATCH[2]}"
KERNEL_VERSION_MAJOR=$(echo "${KERNEL_VERSION}" | grep -o '^[0-9]*')
CPU_CORES=$(grep -m1 'cpu cores' /proc/cpuinfo | grep -o '[0-9]*$' || echo 1)
echo "Installing Lunatik for kernel version ${KERNEL_VERSION} release ${KERNEL_RELEASE}"

echo "Checking git linux-headers-${KERNEL_RELEASE} lua5.5 clang llvm libelf-dev libpcap-dev pahole are installed..."
dpkg --get-selections | grep 'git\s' | grep install &&\
dpkg --get-selections | grep "linux-headers-${KERNEL_RELEASE}\s" | grep install &&\
#dpkg --get-selections | grep 'linux-tools-generic\s' | grep install &&\
dpkg --get-selections | grep 'lua5.5\s' | grep install &&\
dpkg --get-selections | grep 'clang\s' | grep install &&\
dpkg --get-selections | grep 'llvm\s' | grep install &&\
dpkg --get-selections | grep 'libelf-dev' | grep install &&\
dpkg --get-selections | grep 'libpcap-dev' | grep install &&\
dpkg --get-selections | grep 'pahole\s' | grep install || exit 1
# the running kernel's BTF is the base of the modules' BTF on that kernel alone: another release builds with none
[ "$(uname -r)" != "${KERNEL_RELEASE}" ] || cp /sys/kernel/btf/vmlinux "/usr/lib/modules/${KERNEL_RELEASE}/build/" || exit 1

echo "Compiling and installing resolve_btfids from kernel sources"
cd /usr/local/src &&\
[ -d linux-"${KERNEL_VERSION}" ] ||\
if [[ "${KERNEL_VERSION}" == *-rc* ]]; then
  # cdn.kernel.org publishes no release candidate
  wget -O- "https://github.com/torvalds/linux/archive/refs/tags/v${KERNEL_VERSION}.tar.gz" | tar xzf -
else
  wget -O- "https://cdn.kernel.org/pub/linux/kernel/v${KERNEL_VERSION_MAJOR}.x/linux-${KERNEL_VERSION}.tar.xz" | tar xJf -
fi &&\
cd "linux-${KERNEL_VERSION}"/tools/bpf/resolve_btfids/ &&\
make -j"${CPU_CORES}" &&\
mkdir -p "/usr/src/linux-headers-${KERNEL_RELEASE}/tools/bpf/resolve_btfids/" &&\
cp resolve_btfids "/usr/src/linux-headers-${KERNEL_RELEASE}/tools/bpf/resolve_btfids/" || exit 1
echo "Compiling and installing bpftool"
cd ../bpftool &&\
make -j"${CPU_CORES}" && make install &&\
mv /usr/sbin/bpftool /usr/sbin/bpftool.orig ; ln -s /usr/local/sbin/bpftool /usr/sbin/bpftool || exit 1

echo "Compiling and installing Lunatik"
if [ -d "${LUNATIK_DIR}" ]; then
  cd "${LUNATIK_DIR}" && git pull --ff-only && git submodule update --init
  make clean
else
  git clone --recurse-submodules https://github.com/luainkernel/lunatik "${LUNATIK_DIR}"
  cd "${LUNATIK_DIR}"
fi
make -j"${CPU_CORES}" KERNEL_RELEASE="${KERNEL_RELEASE}" && make KERNEL_RELEASE="${KERNEL_RELEASE}" install || exit 1

echo "Compiling and installing xdp-loader" &&\
if [ -d "${XDP_DIR}" ]; then
  cd "${XDP_DIR}" && git pull --ff-only
  make clean
else
  git clone --recurse-submodules https://github.com/xdp-project/xdp-tools "${XDP_DIR}"
fi
cd "${XDP_DIR}"/lib/libbpf/src && make && sudo DESTDIR=/ make install &&\
cd ../../../ && make clean && make -j"${CPU_CORES}" libxdp &&\
cd xdp-loader && make && sudo make install || exit 1

rm -r /usr/local/src/"linux-${KERNEL_VERSION}"

