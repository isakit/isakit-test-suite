# Runs a curated subset of the llvm-test-suite and the CoreMark benchmark as
# static AArch64 Linux executables on an ISAKit user-mode simulator.
#
#   make check    Builds and runs the llvm-test-suite subset.
#   make bench    Builds and runs CoreMark.
#
# SIM selects the simulator. When SIM keeps its default, the simulator is
# generated with ISAKIT and built under BUILD.

ISAKIT ?= isakit
BUILD ?= build
SIM ?= $(BUILD)/sim/isakit-user
JOBS ?= $(shell nproc)
LIT ?= lit
TARGET_CC ?= clang --target=aarch64-linux-gnu

# The per-test limit in seconds.
TIMEOUT ?= 60

# CoreMark calibrates the iteration count when it is 0. A fixed count must
# run for at least 10 seconds for CoreMark to report a valid result.
COREMARK_ITERATIONS ?= 0
COREMARK_CFLAGS ?= -O2

LTS = external/llvm-test-suite
LTS_BUILD = $(BUILD)/llvm-test-suite
LTS_TESTS = SingleSource/UnitTests SingleSource/Regression \
	    SingleSource/Benchmarks
LTS_EXCLUDE := $(shell grep -v '^\#' llvm-test-suite.exclude | grep . | \
		 paste -sd'|')

COREMARK = external/coremark
COREMARK_BUILD = $(BUILD)/coremark
COREMARK_SRCS = $(addprefix $(COREMARK)/,core_list_join.c core_main.c \
		core_matrix.c core_state.c core_util.c posix/core_portme.c)

.PHONY: all check bench lts-build sim clean

all: check bench

sim: $(SIM)

$(BUILD)/sim/isakit-user:
	$(ISAKIT) --target=aarch64 \
	  --config=$$($(ISAKIT) --print-sysroot)/aarch64/configs/linux-user.yaml \
	  --c-project=$(BUILD)/sim
	$(MAKE) -C $(BUILD)/sim

lts-build: $(SIM)
	cmake -G Ninja -S $(LTS) -B $(LTS_BUILD) \
	  -C $(LTS)/cmake/caches/O2.cmake \
	  -DCMAKE_TOOLCHAIN_FILE=$(CURDIR)/cmake/aarch64-linux-gnu.cmake \
	  -DCMAKE_PROJECT_test-suite_INCLUDE=$(CURDIR)/cmake/isakit.cmake \
	  -DTEST_SUITE_SUBDIRS=SingleSource \
	  -DSMALL_PROBLEM_SIZE=ON \
	  -DTEST_SUITE_USER_MODE_EMULATION=ON \
	  -DTEST_SUITE_RUN_UNDER=$(abspath $(SIM)) > /dev/null
	ninja -C $(LTS_BUILD) -j$(JOBS) --quiet

check: lts-build
	$(LIT) -s -j$(JOBS) --timeout $(TIMEOUT) --filter-out '$(LTS_EXCLUDE)' \
	  -o $(LTS_BUILD)/results.json $(addprefix $(LTS_BUILD)/,$(LTS_TESTS))

bench: $(SIM)
	mkdir -p $(COREMARK_BUILD)
	$(TARGET_CC) $(COREMARK_CFLAGS) -static -I$(COREMARK) \
	  -I$(COREMARK)/posix -DFLAGS_STR='"$(COREMARK_CFLAGS) -static"' \
	  $(COREMARK_SRCS) -o $(COREMARK_BUILD)/coremark
	$(SIM) $(COREMARK_BUILD)/coremark 0x0 0x0 0x66 $(COREMARK_ITERATIONS) \
	  7 1 2000 | tee $(COREMARK_BUILD)/run.log
	grep -q 'Correct operation validated' $(COREMARK_BUILD)/run.log

clean:
	rm -rf $(BUILD)
