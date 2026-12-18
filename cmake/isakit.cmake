# Removes from the default build the tests that cannot link against the
# installed libraries. Function multiversioning needs the AArch64 compiler-rt
# builtins, and the libgcc of the RISC-V toolchain has no half-precision
# conversions.
function(isakit_exclude_tests)
  foreach(test aarch64-acle-fmv-features Regression-C-float16-smoke)
    if(TARGET ${test})
      set_target_properties(${test} PROPERTIES EXCLUDE_FROM_ALL ON)
    endif()
  endforeach()
endfunction()
cmake_language(DEFER DIRECTORY ${CMAKE_SOURCE_DIR} CALL isakit_exclude_tests)
