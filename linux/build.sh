#!/bin/sh
# Builds what a RISC-V system simulator boots: the OpenSBI firmware, a Linux
# kernel with an Alpine Linux root file system, and the device tree of the
# machine.
#
# Usage: linux/build.sh OUT DOWNLOADS
#
# Writes fw_jump.elf, Image, and machine.dtb to OUT. The sources of Linux and
# the root file system are downloaded to DOWNLOADS, unless they are there, and
# checked against the sums below. Needs clang, lld, and the LLVM binary
# utilities with the RISC-V target, flex, bison, bc, and xz. JOBS is the
# number of processes, one for each processor by default.

set -e
mkdir -p "$1" "$2"
OUT=$(cd "$1" && pwd)
DOWNLOADS=$(cd "$2" && pwd)
cd "$(dirname "$0")/.."
CONFIG=linux/riscv64
JOBS=${JOBS:-$(getconf _NPROCESSORS_ONLN)}
# The variables of a calling make do not apply to the builds here.
unset MAKEFLAGS MFLAGS MAKELEVEL MAKEOVERRIDES ARCH

LINUX_VERSION=6.18.70
LINUX_SHA256=92226180b2aebb92a50e71842f84d94d032ac5bbca38adbb9fd975ddeba4c31c
ALPINE_VERSION=3.25.1
ALPINE_SHA256=a063c755016f21902d3fee36674737e9dffd2008b610eeefe59221512c93cd72

# Downloads a file and checks it, unless it is there. A file has its name only
# once it is complete.
fetch() {
    file=$DOWNLOADS/${1##*/}
    [ -f "$file" ] && return
    curl -fL -o "$file.partial" "$1"
    echo "$2  $file.partial" | sha256sum -c --quiet
    mv "$file.partial" "$file"
}

if [ ! -f external/opensbi/Makefile ]; then
    echo "linux/build.sh: run git submodule update --init external/opensbi" >&2
    exit 1
fi

LINUX=$DOWNLOADS/linux-$LINUX_VERSION
fetch "https://cdn.kernel.org/pub/linux/kernel/v${LINUX_VERSION%%.*}.x/linux-$LINUX_VERSION.tar.xz" "$LINUX_SHA256"
if [ ! -d "$LINUX" ]; then
    rm -rf "$DOWNLOADS/partial"
    mkdir "$DOWNLOADS/partial"
    tar xJf "$LINUX.tar.xz" -C "$DOWNLOADS/partial"
    mv "$DOWNLOADS/partial/linux-$LINUX_VERSION" "$LINUX"
    rmdir "$DOWNLOADS/partial"
fi
ALPINE=alpine-minirootfs-$ALPINE_VERSION-riscv64.tar.gz
fetch "https://dl-cdn.alpinelinux.org/alpine/v${ALPINE_VERSION%.*}/releases/riscv64/$ALPINE" "$ALPINE_SHA256"

make -s -C external/opensbi -j"$JOBS" LLVM=1 PLATFORM=generic O="$OUT/opensbi"
cp "$OUT/opensbi/platform/generic/firmware/fw_jump.elf" "$OUT"

rm -rf "$OUT/rootfs"
mkdir "$OUT/rootfs"
tar xzf "$DOWNLOADS/$ALPINE" -C "$OUT/rootfs" --no-same-owner
cp $CONFIG/init "$OUT/rootfs/init"
cat > "$OUT/nodes.txt" <<END
dir /dev 0755 0 0
nod /dev/console 0600 0 0 c 5 1
END
cat $CONFIG/kernel.config - > "$OUT/kernel.config" <<END
CONFIG_INITRAMFS_SOURCE="$OUT/rootfs $OUT/nodes.txt"
CONFIG_INITRAMFS_ROOT_UID=$(id -u)
CONFIG_INITRAMFS_ROOT_GID=$(id -g)
END
kernel() {
    make -s -C "$LINUX" -j"$JOBS" ARCH=riscv LLVM=1 O="$OUT/linux" \
        KBUILD_BUILD_USER=isakit KBUILD_BUILD_HOST=isakit \
        KCONFIG_ALLCONFIG="$OUT/kernel.config" "$@"
}
mkdir -p "$OUT/linux"
kernel allnoconfig
kernel scripts_dtc Image
"$OUT/linux/scripts/dtc/dtc" -I dts -O dtb -o "$OUT/machine.dtb" \
    $CONFIG/machine.dts
# The Makefile takes the outputs for complete when Image is new.
cp "$OUT/linux/arch/riscv/boot/Image" "$OUT/Image.partial"
mv "$OUT/Image.partial" "$OUT/Image"
