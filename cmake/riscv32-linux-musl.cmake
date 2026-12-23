# Cross-compiles static RV32GC Linux executables with clang, using the sysroot
# in RISCV32_SYSROOT that riscv32/sysroot.sh builds.
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR riscv32)

set(RISCV32_SYSROOT "" CACHE PATH "Sysroot of riscv32/sysroot.sh")

set(CMAKE_C_COMPILER clang)
set(CMAKE_CXX_COMPILER clang++)
set(CMAKE_C_COMPILER_TARGET riscv32-linux-musl)
set(CMAKE_CXX_COMPILER_TARGET riscv32-linux-musl)
set(CMAKE_SYSROOT ${RISCV32_SYSROOT})
set(CMAKE_STRIP llvm-strip)

# The libraries are those of LLVM in the sysroot. The Makefile sets the flags of
# CMake to those of MARCH, so these are options.
set(CMAKE_TRY_COMPILE_PLATFORM_VARIABLES RISCV32_SYSROOT)
add_compile_options(-mabi=ilp32d -resource-dir=${RISCV32_SYSROOT}/clang
                    $<$<COMPILE_LANGUAGE:CXX>:-stdlib=libc++>)
set(CMAKE_EXE_LINKER_FLAGS_INIT
    "-mabi=ilp32d -resource-dir=${RISCV32_SYSROOT}/clang -rtlib=compiler-rt -unwindlib=libunwind -stdlib=libc++ -static -fuse-ld=lld")

set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
