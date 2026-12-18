# Cross-compiles static RV64GC Linux executables with clang, using the
# binutils and libraries of the GNU riscv64-unknown-linux-gnu toolchain in
# RISCV64_TOOLCHAIN.
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR riscv64)

set(RISCV64_TOOLCHAIN /opt/gnu-riscv64-unknown-linux-gnu CACHE PATH
    "GNU riscv64-unknown-linux-gnu toolchain")

set(CMAKE_C_COMPILER clang)
set(CMAKE_CXX_COMPILER clang++)
set(CMAKE_C_COMPILER_TARGET riscv64-unknown-linux-gnu)
set(CMAKE_CXX_COMPILER_TARGET riscv64-unknown-linux-gnu)
set(CMAKE_C_COMPILER_EXTERNAL_TOOLCHAIN ${RISCV64_TOOLCHAIN})
set(CMAKE_CXX_COMPILER_EXTERNAL_TOOLCHAIN ${RISCV64_TOOLCHAIN})
set(CMAKE_SYSROOT ${RISCV64_TOOLCHAIN}/sysroot)
# The test suite hashes stripped executables, and llvm-strip rejects the
# relocation sections that GNU ld writes in static RISC-V executables.
set(CMAKE_STRIP ${RISCV64_TOOLCHAIN}/bin/riscv64-unknown-linux-gnu-strip)

set(CMAKE_EXE_LINKER_FLAGS_INIT "-static")

set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
