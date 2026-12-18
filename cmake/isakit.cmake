# Removes from the default build the tests that cannot link against the
# installed AArch64 libraries. Function multiversioning needs the AArch64
# compiler-rt builtins.
cmake_language(DEFER DIRECTORY ${CMAKE_SOURCE_DIR} CALL
  set_target_properties aarch64-acle-fmv-features
  PROPERTIES EXCLUDE_FROM_ALL ON)
