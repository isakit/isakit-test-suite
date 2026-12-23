#!/bin/sh
# Builds what a system simulator boots: a Linux kernel with an Alpine Linux root
# file system, the device tree of the machine, and the OpenSBI firmware for
# RISC-V. Alpine Linux has no RV32, whose root file system is BusyBox.
#
# Usage: linux/build.sh ARCH OUT DOWNLOADS [GUEST MONITOR]
#
# Writes Image, machine.dtb except for x86_64, and for RISC-V, fw_jump.elf to
# OUT. With GUEST, an earlier OUT, the kernel has KVM and its root file system
# has that kernel and the program MONITOR, which runs it in a virtual machine.
# The sources of Linux and the root file system are downloaded to DOWNLOADS,
# unless they are there, and checked against sums. Needs clang, lld, and the
# LLVM binary utilities with the target ARCH, flex, bison, bc, curl, and xz, for
# x86_64 the development files of libelf, and for riscv32 bzip2 and in
# RISCV32_SYSROOT the sysroot of riscv32/sysroot.sh. JOBS is the number of
# processes, one for each processor by default.

set -e
TARGET=$1
mkdir -p "$2" "$3"
OUT=$(cd "$2" && pwd)
DOWNLOADS=$(cd "$3" && pwd)
GUEST_IMAGE=${4:+$(realpath "$4/Image")}
MONITOR=${5:+$(realpath "$5")}
SYSROOT=${RISCV32_SYSROOT:+$(realpath "$RISCV32_SYSROOT")}
cd "$(dirname "$0")/.."
CONFIG=linux/$TARGET
MACHINE=$CONFIG/machine.dts
CONFIGS=$CONFIG/kernel.config
if [ -n "$GUEST_IMAGE" ]; then
    MACHINE=$CONFIG/kvm/host.dts
    CONFIGS="$CONFIGS $CONFIG/kvm/kernel.config"
fi
JOBS=${JOBS:-$(getconf _NPROCESSORS_ONLN)}
# The variables of a calling make do not apply to the builds here.
unset MAKEFLAGS MFLAGS MAKELEVEL MAKEOVERRIDES ARCH

. ./sources.sh
ALPINE_VERSION=3.25.1

# The name of the architecture in the sources of Linux, the file of the kernel
# that the simulator loads, and the sum of the root file system.
KERNEL_IMAGE=Image
case $TARGET in
aarch64)
    KERNEL_ARCH=arm64
    ALPINE_SHA256=ec3045bc27d4fdb0a6f4405f7f8a71058477832225c03f853f062e949d442964
    ;;
riscv64)
    KERNEL_ARCH=riscv
    ALPINE_SHA256=a063c755016f21902d3fee36674737e9dffd2008b610eeefe59221512c93cd72
    ;;
riscv32)
    KERNEL_ARCH=riscv
    ;;
x86_64)
    KERNEL_ARCH=x86_64
    KERNEL_IMAGE=vmlinux
    ALPINE_SHA256=b1382140c8e6c1b83d2aa7a1e2f1ea96d049110e9e75f79ea64af63ec0fa5a53
    ;;
*)
    echo "linux/build.sh: ARCH must be aarch64, riscv64, riscv32, or x86_64" >&2
    exit 1
    ;;
esac

if [ $KERNEL_ARCH = riscv ] && [ ! -f external/opensbi/Makefile ]; then
    echo "linux/build.sh: run git submodule update --init external/opensbi" >&2
    exit 1
fi

fetch_linux
if [ $KERNEL_ARCH = riscv ]; then
    make -s -C external/opensbi -j"$JOBS" LLVM=1 PLATFORM=generic \
        PLATFORM_RISCV_XLEN="${TARGET#riscv}" O="$OUT/opensbi"
    cp "$OUT/opensbi/platform/generic/firmware/fw_jump.elf" "$OUT"
fi

rm -rf "$OUT/rootfs"
mkdir "$OUT/rootfs"
if [ "$TARGET" = riscv32 ]; then
    fetch_source https://busybox.net/downloads/busybox-1.37.0.tar.bz2 \
        3311dff32e746499f4df0d5df04d7eb396382d7e108bb9250e7b519b837043a4
    BUSYBOX=$source
    # Clang takes the pointers to the globals of BusyBox for constant unless
    # BB_GLOBAL_CONST is empty.
    busybox() {
        make -s -C "$BUSYBOX" -j"$JOBS" O="$OUT/busybox" AR=llvm-ar \
            STRIP=llvm-strip OBJCOPY=llvm-objcopy NM=llvm-nm HOSTCC=clang \
            CC="clang --target=riscv32-linux-musl -march=rv32gc -mabi=ilp32d --sysroot=$SYSROOT -resource-dir=$SYSROOT/clang -rtlib=compiler-rt -unwindlib=libunwind -fuse-ld=lld -w -DBB_GLOBAL_CONST=" \
            "$@"
    }
    mkdir -p "$OUT/busybox" "$OUT/rootfs/proc" "$OUT/rootfs/sys" \
        "$OUT/rootfs/root"
    # The tc and hwclock of BusyBox need a queueing discipline and a system call
    # that Linux does not have for RV32, and its accelerated hashes need x86.
    busybox defconfig > /dev/null
    sed -E -e 's/^# CONFIG_STATIC is not set/CONFIG_STATIC=y/' \
        -e 's/^CONFIG_(TC|HWCLOCK|SHA1_HWACCEL|SHA256_HWACCEL)=y/# CONFIG_\1 is not set/' \
        "$OUT/busybox/.config" > "$OUT/busybox.config"
    cp "$OUT/busybox.config" "$OUT/busybox/.config"
    yes '' | busybox oldconfig > /dev/null
    busybox install CONFIG_PREFIX="$OUT/rootfs" > /dev/null
else
    ALPINE=alpine-minirootfs-$ALPINE_VERSION-$TARGET.tar.gz
    fetch "https://dl-cdn.alpinelinux.org/alpine/v${ALPINE_VERSION%.*}/releases/$TARGET/$ALPINE" \
        "$ALPINE_SHA256"
    tar xzf "$DOWNLOADS/$ALPINE" -C "$OUT/rootfs" --no-same-owner
fi
cp linux/init "$OUT/rootfs/init"
cat > "$OUT/nodes.txt" <<END
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1
END
cat $CONFIGS - > "$OUT/kernel.config" <<END
CONFIG_INITRAMFS_SOURCE="$OUT/rootfs $OUT/nodes.txt"
CONFIG_INITRAMFS_ROOT_UID=$(id -u)
CONFIG_INITRAMFS_ROOT_GID=$(id -g)
END
kernel() {
    make -s -C "$LINUX" -j"$JOBS" ARCH=$KERNEL_ARCH LLVM=1 O="$OUT/linux" \
        KBUILD_BUILD_USER=isakit KBUILD_BUILD_HOST=isakit \
        KCONFIG_ALLCONFIG="$OUT/kernel.config" "$@"
}
mkdir -p "$OUT/linux"
kernel allnoconfig
if [ -f "$MACHINE" ]; then
    kernel scripts_dtc
    DTC=$OUT/linux/scripts/dtc/dtc
    "$DTC" -I dts -O dtb -o "$OUT/machine.dtb" "$MACHINE"
fi
if [ -n "$GUEST_IMAGE" ]; then
    mkdir "$OUT/rootfs/guest"
    cp "$GUEST_IMAGE" "$OUT/rootfs/guest/Image"
    cp "$MONITOR" "$OUT/rootfs/guest/monitor"
    "$DTC" -I dts -O dtb -o "$OUT/rootfs/guest/machine.dtb" \
        $CONFIG/kvm/guest.dts
fi
kernel $KERNEL_IMAGE
if [ $KERNEL_IMAGE = Image ]; then
    KERNEL_IMAGE=arch/$KERNEL_ARCH/boot/Image
fi
# The Makefile takes the outputs for complete when Image is new.
cp "$OUT/linux/$KERNEL_IMAGE" "$OUT/Image.partial"
mv "$OUT/Image.partial" "$OUT/Image"
