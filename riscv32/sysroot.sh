#!/bin/sh
# Builds a sysroot for static RV32GC Linux executables: the headers of Linux,
# musl, and the compiler-rt, libunwind, and libc++ of LLVM.
#
# Usage: riscv32/sysroot.sh OUT DOWNLOADS
#
# Writes the libraries to OUT/usr and a resource directory of clang with the
# compiler-rt to OUT/clang. They are complete once OUT/usr/lib/libc++.a is
# there. The sources are downloaded to DOWNLOADS, unless they are there. Needs
# clang, lld, the LLVM binary utilities, cmake, ninja, python3, rsync, curl, and
# xz. JOBS is the number of processes, one for each processor by default.

set -e
mkdir -p "$1" "$2"
OUT=$(cd "$1" && pwd)
DOWNLOADS=$(cd "$2" && pwd)
cd "$(dirname "$0")/.."
JOBS=${JOBS:-$(getconf _NPROCESSORS_ONLN)}
# The variables of a calling make do not apply to the builds here.
unset MAKEFLAGS MFLAGS MAKELEVEL MAKEOVERRIDES ARCH

. ./sources.sh
fetch_linux
fetch_source https://musl.libc.org/releases/musl-1.2.5.tar.gz \
    a9a118bbe84d8764da0ea0d28b3ab3fae8477fc7e4085d90102b8596fc7c75e4
MUSL=$source
fetch_source https://github.com/llvm/llvm-project/releases/download/llvmorg-18.1.8/llvm-project-18.1.8.src.tar.xz \
    0b58557a6d32ceee97c8d533a59b9212d87e0fc4d2833924eb6c611247db2f2a \
    --wildcards '*/compiler-rt/lib/builtins' '*/cmake' '*/libcxx' \
    '*/libcxxabi' '*/libunwind' '*/runtimes' '*/llvm/utils/lit' \
    '*/llvm/utils/llvm-lit'
LLVM=$source

BUILD=$OUT/build
RESOURCES=$OUT/clang
mkdir -p "$BUILD/musl" "$RESOURCES/lib/linux" "$OUT/usr/lib"
ln -sfn "$(clang -print-resource-dir)/include" "$RESOURCES/include"
FLAGS="-march=rv32gc -mabi=ilp32d -resource-dir=$RESOURCES"
CC="clang --target=riscv32-linux-musl $FLAGS"

make -s -C "$LINUX" ARCH=riscv LLVM=1 O="$BUILD/headers" \
    INSTALL_HDR_PATH="$OUT/usr" headers_install

# The compiler-rt needs the headers of musl, and musl needs the compiler-rt.
cd "$BUILD/musl"
CC=$CC AR=llvm-ar RANLIB=llvm-ranlib \
    LIBCC="$RESOURCES/lib/linux/libclang_rt.builtins-riscv32.a" \
    "$MUSL/configure" --target=riscv32-linux-musl --prefix=/usr \
    --disable-shared > /dev/null
make -s DESTDIR="$OUT" install-headers

# Configures and builds a part of LLVM with the options after its sources.
llvm_build() {
    name=$1 sources=$2
    shift 2
    set -- "$@" -DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=riscv32 \
        -DCMAKE_SYSROOT="$OUT" -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_AR="$(command -v llvm-ar)" \
        -DCMAKE_RANLIB="$(command -v llvm-ranlib)" \
        -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY
    for language in C CXX ASM; do
        compiler=clang
        [ $language = CXX ] && compiler=clang++
        set -- "$@" -DCMAKE_${language}_COMPILER=$compiler \
            -DCMAKE_${language}_COMPILER_TARGET=riscv32-linux-musl \
            "-DCMAKE_${language}_FLAGS=$FLAGS"
    done
    cmake -G Ninja -S "$LLVM/$sources" -B "$BUILD/$name" "$@" \
        --log-level=ERROR -Wno-dev --no-warn-unused-cli > "$BUILD/$name.log"
    ninja -C "$BUILD/$name" -j"$JOBS" --quiet
}

llvm_build compiler-rt compiler-rt/lib/builtins \
    -DCOMPILER_RT_DEFAULT_TARGET_ONLY=ON -DCOMPILER_RT_BUILD_CRT=ON
cp "$BUILD"/compiler-rt/lib/linux/* "$RESOURCES/lib/linux"
make -s -j"$JOBS" DESTDIR="$OUT" install

set --
for library in LIBUNWIND LIBCXXABI LIBCXX; do
    set -- "$@" -D${library}_ENABLE_SHARED=OFF -D${library}_INCLUDE_TESTS=OFF \
        -D${library}_INCLUDE_DOCS=OFF -D${library}_USE_COMPILER_RT=ON
done
llvm_build runtimes runtimes "$@" \
    "-DLLVM_ENABLE_RUNTIMES=libunwind;libcxxabi;libcxx" \
    -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_DOCS=OFF \
    -DLIBCXXABI_USE_LLVM_UNWINDER=ON -DLIBCXXABI_ENABLE_STATIC_UNWINDER=ON \
    -DLIBCXX_HAS_MUSL_LIBC=ON -DLIBCXX_CXX_ABI=libcxxabi \
    -DLIBCXX_ENABLE_STATIC_ABI_LIBRARY=ON -DLIBCXX_INCLUDE_BENCHMARKS=OFF \
    -DCMAKE_INSTALL_PREFIX="$OUT/usr"
# The Makefile takes the sysroot for complete when libc++.a is new.
ninja -C "$BUILD/runtimes" --quiet install > /dev/null
touch "$OUT/usr/lib/libc++.a"
