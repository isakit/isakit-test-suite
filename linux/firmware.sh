#!/bin/sh
# Builds Trusted Firmware-A for the machine of the AArch64 system runtime with
# EL3. It starts the kernel that the simulator has loaded.
#
# Usage: linux/firmware.sh OUT LINUX_BUILD
#
# Writes machine.dtb, fip.bin, and bl1.elf to OUT. LINUX_BUILD is an earlier OUT
# of linux/build.sh, whose device tree compiler and sources of Linux the build
# uses. Needs clang, lld, and the LLVM binary utilities.

set -e
mkdir -p "$1"
OUT=$(cd "$1" && pwd)
LINUX=$(cd "$2/linux" && pwd)
cd "$(dirname "$0")/.."
SOURCE=external/arm-trusted-firmware
JOBS=${JOBS:-$(getconf _NPROCESSORS_ONLN)}
# The variables of a calling make do not apply to the build here.
unset MAKEFLAGS MFLAGS MAKELEVEL MAKEOVERRIDES ARCH BUILD

if [ ! -f $SOURCE/Makefile ]; then
    echo "linux/firmware.sh: run git submodule update --init $SOURCE" >&2
    exit 1
fi

"$LINUX/scripts/dtc/dtc" -I dts -O dtb -o "$OUT/machine.dtb" \
    linux/aarch64/kvm/host.dts
# Unpacks over an earlier copy, whose files all become new for the build.
mkdir -p "$OUT/source"
git -C $SOURCE archive HEAD | tar xm -C "$OUT/source"
patch -s -d "$OUT/source" -p1 < linux/aarch64/firmware/machine.patch
# The library for device trees comes from the sources of Linux, which lack the
# list of its files.
LIBFDT=$OUT/source/contrib/dtc/libfdt
mkdir -p "$LIBFDT"
cp "$LINUX"/source/scripts/dtc/libfdt/*.[ch] "$LIBFDT"
(cd "$LIBFDT" && echo LIBFDT_SRCS = fdt*.c) > "$LIBFDT/Makefile.libfdt"
# A static fiptool does without OpenSSL.
make -s -C "$OUT/source" -j"$JOBS" CC=clang LD=ld.lld PLAT=qemu STATIC=1 \
    QEMU_USE_GIC_DRIVER=QEMU_GICV3 ARM_LINUX_KERNEL_AS_BL33=1 \
    PRELOADED_BL33_BASE=0x40200000 bl1 fip
RELEASE=$OUT/source/build/qemu/release
cp "$RELEASE/fip.bin" "$OUT"
cp "$RELEASE/bl1/bl1.elf" "$OUT/bl1.partial"
# The Makefile takes the outputs for complete when bl1.elf is new.
mv "$OUT/bl1.partial" "$OUT/bl1.elf"
