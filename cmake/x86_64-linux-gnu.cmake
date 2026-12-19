# Compiles static x86-64 Linux executables with clang, using the binutils and
# libraries of an x86-64 GNU toolchain, which is the host toolchain of an
# x86-64 Linux host.
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR x86_64)

set(CMAKE_C_COMPILER clang)
set(CMAKE_CXX_COMPILER clang++)
set(CMAKE_C_COMPILER_TARGET x86_64-linux-gnu)
set(CMAKE_CXX_COMPILER_TARGET x86_64-linux-gnu)

set(CMAKE_EXE_LINKER_FLAGS_INIT "-static")

# The test suite runs a program to detect the CPU of an x86 target, which a
# cross build cannot do. The simulator implements the x86-64 baseline.
set(X86CPU_ARCH x86-64 CACHE STRING "CPU of the x86 target")

set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
