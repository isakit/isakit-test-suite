# Runs a curated subset of the llvm-test-suite and the CoreMark benchmark as
# static Linux executables on an ISAKit user-mode simulator.
#
#   make check          Builds and runs the llvm-test-suite subset.
#   make check-matrix   Runs make check once for each -march in MARCHES.
#   make bench          Builds and runs CoreMark.
#   make check-linux    Boots Linux on a system-mode simulator and checks the
#                       commands that it runs.
#   make linux          Boots Linux to a shell. Ctrl-A x ends the simulator.
#   make check-kvm      Boots Linux at EL2 on a system-mode simulator, and a
#                       second Linux in a virtual machine of the first, and
#                       checks the commands that they run.
#   make check-firmware Boots Trusted Firmware-A at EL3 on a system-mode
#                       simulator, which starts Linux, and checks both.
#
# ARCH selects the guest, aarch64 (the default), riscv64, riscv32, or x86_64.
# SIM selects the simulator. When SIM keeps its default, the simulator is
# generated with ISAKIT from the specification of ARCH in its sysroot and
# built under BUILD.
#
# MARCH selects the -march of the test programs, and the default of the
# compiler when it is empty. Each MARCH builds in its own directory. MARCHES
# defaults to the baseline of ARCH and the extensions that its linux-user
# simulator implements, so that the compiler uses their instructions.
#
# Linux boots with every ARCH, and runs virtual machines and the firmware with
# ARCH=aarch64. SYSTEM_SIM, KVM_SIM, and FIRMWARE_SIM select the simulators,
# which are generated like SIM by default. The kernel and its root file system
# are downloaded to DOWNLOADS.
#
# RISC-V executables are built with clang and the libraries of a GNU
# riscv64-unknown-linux-gnu toolchain installed in RISCV64_TOOLCHAIN. Those for
# RV32 are built with clang and the sysroot that riscv32/sysroot.sh builds from
# sources, which are downloaded to DOWNLOADS, unless RISCV32_SYSROOT names
# another.

ARCH ?= aarch64
ISAKIT ?= isakit
BUILD ?= build/$(ARCH)
SIM ?= $(BUILD)/sim/isakit-user
SYSTEM_SIM ?= $(BUILD)/system-sim/isakit-system
KVM_SIM ?= $(BUILD)/kvm-sim/isakit-system
FIRMWARE_SIM ?= $(BUILD)/firmware-sim/isakit-system
DOWNLOADS ?= build/downloads
JOBS ?= $(shell nproc)
LIT ?= lit
RISCV64_TOOLCHAIN ?= /opt/gnu-riscv64-unknown-linux-gnu
RISCV32_SYSROOT ?= $(BUILD)/sysroot
TOOLCHAIN_FILE = cmake/$(ARCH)-linux-gnu.cmake

ifeq ($(ARCH),aarch64)
TARGET_CC ?= clang --target=aarch64-linux-gnu
TOOLCHAIN_FLAGS =
else ifeq ($(ARCH),riscv64)
TARGET_CC ?= clang --target=riscv64-unknown-linux-gnu \
	     --gcc-toolchain=$(RISCV64_TOOLCHAIN) \
	     --sysroot=$(RISCV64_TOOLCHAIN)/sysroot
TOOLCHAIN_FLAGS = -DRISCV64_TOOLCHAIN=$(RISCV64_TOOLCHAIN)
else ifeq ($(ARCH),riscv32)
TARGET_CC ?= clang --target=riscv32-linux-musl -mabi=ilp32d \
	     --sysroot=$(RISCV32_SYSROOT) \
	     -resource-dir=$(RISCV32_SYSROOT)/clang -rtlib=compiler-rt \
	     -unwindlib=libunwind -fuse-ld=lld
TOOLCHAIN_FILE = cmake/riscv32-linux-musl.cmake
TOOLCHAIN_FLAGS = -DRISCV32_SYSROOT=$(abspath $(RISCV32_SYSROOT))
TOOLCHAIN = $(RISCV32_SYSROOT)/usr/lib/libc++.a
else ifeq ($(ARCH),x86_64)
TARGET_CC ?= clang --target=x86_64-linux-gnu
TOOLCHAIN_FLAGS =
else
$(error ARCH must be aarch64, riscv64, riscv32, or x86_64)
endif

MARCH ?=
MARCHES_aarch64 = armv8-a armv8-a+crc+lse \
	armv8.2-a+crypto+sha3+sm4+dotprod+i8mm+rcpc+flagm+rng
MARCHES_riscv64 = rv64gc \
	rv64gc_zba_zbb_zbs_zicond_zcb_zfa_zfhmin_zicbom_zicboz_zicbop_zihintpause_zawrs
MARCHES_riscv32 = rv32gc \
	rv32gc_zba_zbb_zbs_zicond_zcb_zfa_zfhmin_zicbom_zicboz_zicbop_zihintpause_zawrs
MARCHES_x86_64 = x86-64
MARCHES ?= $(MARCHES_$(ARCH))
MARCH_FLAGS = $(if $(MARCH),-march=$(MARCH))
MARCH_SUFFIX = $(if $(MARCH),-$(MARCH))

# Clang limits _BitInt to 128 bits on AArch64 hosts without the flag.
ifneq ($(filter aarch64 arm64,$(shell uname -m)),)
SYSTEM_SIM_CC ?= clang -Xclang -fexperimental-max-bitint-width=8388608
else
SYSTEM_SIM_CC ?= clang
endif

# The per-test limit in seconds.
TIMEOUT ?= 60

# CoreMark calibrates the iteration count when it is 0. A fixed count must
# run for at least 10 seconds for CoreMark to report a valid result.
COREMARK_ITERATIONS ?= 0
COREMARK_CFLAGS ?= -O2

LTS = external/llvm-test-suite
LTS_BUILD = $(BUILD)/llvm-test-suite$(MARCH_SUFFIX)
LTS_TESTS = SingleSource/UnitTests SingleSource/Regression \
	    SingleSource/Benchmarks
LTS_EXCLUDE := $(shell cat llvm-test-suite.exclude \
		 $(wildcard llvm-test-suite-$(ARCH).exclude) | \
		 grep -v '^\#' | grep . | paste -sd'|')

COREMARK = external/coremark
COREMARK_BUILD = $(BUILD)/coremark$(MARCH_SUFFIX)
COREMARK_SRCS = $(addprefix $(COREMARK)/,core_list_join.c core_main.c \
		core_matrix.c core_state.c core_util.c posix/core_portme.c)

LINUX = linux/$(ARCH)
LINUX_BUILD = $(BUILD)/linux
LINUX_FIRMWARE_riscv64 = $(LINUX_BUILD)/fw_jump.elf
LINUX_FIRMWARE_riscv32 = $(LINUX_BUILD)/fw_jump.elf
# The device tree of the machine, which a PC does not have.
LINUX_TREE = $(if $(wildcard $(LINUX)/machine.dts),$(LINUX_BUILD)/machine.dtb)
LINUX_FILES = $(LINUX_BUILD)/Image $(LINUX_TREE) $(LINUX_FIRMWARE_$(ARCH))
LINUX_BOOT_aarch64 = $(LINUX_BUILD)/Image
LINUX_BOOT_riscv64 = -l 0x80200000:$(LINUX_BUILD)/Image \
		     $(LINUX_FIRMWARE_riscv64)
LINUX_BOOT_riscv32 = -l 0x80400000:$(LINUX_BUILD)/Image \
		     $(LINUX_FIRMWARE_riscv32)
LINUX_BOOT_x86_64 = $(LINUX_BUILD)/Image
LINUX_BOOT = $(SYSTEM_SIM) $(addprefix -d ,$(LINUX_TREE)) $(LINUX_BOOT_$(ARCH))

KVM = $(LINUX)/kvm
KVM_BUILD = $(BUILD)/kvm

FIRMWARE = $(LINUX)/firmware
FIRMWARE_BUILD = $(BUILD)/firmware
BUILD_FIRMWARE = JOBS=$(JOBS) linux/firmware.sh $(FIRMWARE_BUILD) $(LINUX_BUILD)

.PHONY: all check check-matrix bench check-firmware check-kvm check-linux \
	linux lts-build sim system-sim clean

all: check bench

sim: $(SIM)

$(BUILD)/sim/isakit-user:
	$(ISAKIT) --target=$(ARCH) \
	  --config=$$($(ISAKIT) --print-sysroot)/$(ARCH)/configs/linux-user.yaml \
	  --c-project=$(BUILD)/sim
	$(MAKE) -C $(BUILD)/sim

$(BUILD)/sysroot/usr/lib/libc++.a: riscv32/sysroot.sh sources.sh
	JOBS=$(JOBS) riscv32/sysroot.sh $(BUILD)/sysroot $(DOWNLOADS)

lts-build: $(SIM) $(TOOLCHAIN)
	cmake -G Ninja -S $(LTS) -B $(LTS_BUILD) \
	  -C $(LTS)/cmake/caches/O2.cmake \
	  -DCMAKE_TOOLCHAIN_FILE=$(CURDIR)/$(TOOLCHAIN_FILE) \
	  $(TOOLCHAIN_FLAGS) \
	  -DCMAKE_PROJECT_test-suite_INCLUDE=$(CURDIR)/cmake/isakit.cmake \
	  -DCMAKE_C_FLAGS="$(MARCH_FLAGS)" -DCMAKE_CXX_FLAGS="$(MARCH_FLAGS)" \
	  -DTEST_SUITE_SUBDIRS=SingleSource \
	  -DSMALL_PROBLEM_SIZE=ON \
	  -DTEST_SUITE_USER_MODE_EMULATION=ON \
	  -DTEST_SUITE_RUN_UNDER=$(abspath $(SIM)) > /dev/null
	ninja -C $(LTS_BUILD) -j$(JOBS) --quiet

check: lts-build
	$(LIT) -s -j$(JOBS) --timeout $(TIMEOUT) --filter-out '$(LTS_EXCLUDE)' \
	  -o $(LTS_BUILD)/results.json $(addprefix $(LTS_BUILD)/,$(LTS_TESTS))

# Runs every -march even when one fails, and fails when any does.
check-matrix: $(SIM)
	@status=0; for march in $(MARCHES); do \
	  echo "== MARCH=$$march"; \
	  $(MAKE) --no-print-directory check MARCH=$$march || status=1; \
	done; exit $$status

bench: $(SIM) $(TOOLCHAIN)
	mkdir -p $(COREMARK_BUILD)
	$(TARGET_CC) $(COREMARK_CFLAGS) $(MARCH_FLAGS) -static -I$(COREMARK) \
	  -I$(COREMARK)/posix \
	  -DFLAGS_STR='"$(COREMARK_CFLAGS) $(MARCH_FLAGS) -static"' \
	  $(COREMARK_SRCS) -o $(COREMARK_BUILD)/coremark
	$(SIM) $(COREMARK_BUILD)/coremark 0x0 0x0 0x66 $(COREMARK_ITERATIONS) \
	  7 1 2000 | tee $(COREMARK_BUILD)/run.log
	grep -q 'Correct operation validated' $(COREMARK_BUILD)/run.log

system-sim: $(SYSTEM_SIM)

$(BUILD)/system-sim/isakit-system:
	$(ISAKIT) --target=$(ARCH) \
	  --config=$$($(ISAKIT) --print-sysroot)/$(ARCH)/configs/linux-system.yaml \
	  --c-project=$(BUILD)/system-sim --c-runtime=system
	$(MAKE) -C $(BUILD)/system-sim CC="$(SYSTEM_SIM_CC)"

# linux/build.sh writes every file of the boot, and Image last.
$(LINUX_BUILD)/Image: linux/build.sh sources.sh $(wildcard $(LINUX)/*.config \
		      $(LINUX)/*.dts linux/init \
		      .git/modules/external/opensbi/HEAD) $(TOOLCHAIN)
	JOBS=$(JOBS) RISCV32_SYSROOT=$(if $(TOOLCHAIN),$(RISCV32_SYSROOT)) \
	  linux/build.sh $(ARCH) $(LINUX_BUILD) $(DOWNLOADS)

$(LINUX_BUILD)/fw_jump.elf $(LINUX_BUILD)/machine.dtb: $(LINUX_BUILD)/Image
	@test -f $@ || { rm -f $< && $(MAKE) $<; }

linux: $(LINUX_FILES) $(SYSTEM_SIM)
	$(LINUX_BOOT)

check-linux: $(LINUX_FILES) $(SYSTEM_SIM)
	timeout $(TIMEOUT) $(LINUX_BOOT) < $(LINUX)/commands.txt \
	  > $(LINUX_BUILD)/run.log
	linux/check.sh $(LINUX)/expected.txt < $(LINUX_BUILD)/run.log

$(BUILD)/kvm-sim/isakit-system:
	$(ISAKIT) --target=$(ARCH) \
	  --config=$$($(ISAKIT) --print-sysroot)/$(ARCH)/configs/linux-system-el2.yaml \
	  --c-project=$(BUILD)/kvm-sim --c-runtime=system
	$(MAKE) -C $(BUILD)/kvm-sim CC="$(SYSTEM_SIM_CC)"

$(KVM_BUILD)/monitor: $(KVM)/monitor.c
	mkdir -p $(KVM_BUILD)
	$(TARGET_CC) -O2 -Wall -Wextra -static $< -o $@

$(KVM_BUILD)/Image: $(LINUX_BUILD)/Image $(KVM_BUILD)/monitor \
		    $(wildcard $(KVM)/*.config $(KVM)/*.dts)
	JOBS=$(JOBS) linux/build.sh $(ARCH) $(KVM_BUILD) $(DOWNLOADS) \
	  $(LINUX_BUILD) $(KVM_BUILD)/monitor

$(KVM_BUILD)/machine.dtb: $(KVM_BUILD)/Image
	@test -f $@ || { rm -f $< && $(MAKE) $<; }

ifeq ($(wildcard $(KVM)),)
check-kvm:
	$(error Linux runs virtual machines only with ARCH=aarch64)
else
check-kvm: $(KVM_BUILD)/Image $(KVM_BUILD)/machine.dtb $(KVM_SIM)
	timeout $(TIMEOUT) $(KVM_SIM) -d $(KVM_BUILD)/machine.dtb \
	  $(KVM_BUILD)/Image < $(KVM)/commands.txt > $(KVM_BUILD)/run.log
	linux/check.sh $(KVM)/expected.txt < $(KVM_BUILD)/run.log
endif

$(BUILD)/firmware-sim/isakit-system:
	$(ISAKIT) --target=$(ARCH) \
	  --config=$$($(ISAKIT) --print-sysroot)/$(ARCH)/configs/linux-system-el3.yaml \
	  --c-project=$(BUILD)/firmware-sim --c-runtime=system
	$(MAKE) -C $(BUILD)/firmware-sim CC="$(SYSTEM_SIM_CC)"

$(FIRMWARE_BUILD)/bl1.elf: $(LINUX_BUILD)/Image linux/firmware.sh \
			   $(wildcard $(FIRMWARE)/*.patch $(KVM)/host.dts \
			   .git/modules/external/arm-trusted-firmware/HEAD)
	$(BUILD_FIRMWARE)

$(FIRMWARE_BUILD)/fip.bin $(FIRMWARE_BUILD)/machine.dtb: $(FIRMWARE_BUILD)/bl1.elf
	@test -f $@ || $(BUILD_FIRMWARE)

# The firmware is in the flash memory, and the device tree and Linux are where
# it expects them in the RAM.
ifeq ($(wildcard $(FIRMWARE)),)
check-firmware:
	$(error The firmware runs only with ARCH=aarch64)
else
check-firmware: $(FIRMWARE_BUILD)/bl1.elf $(FIRMWARE_BUILD)/fip.bin \
		$(FIRMWARE_BUILD)/machine.dtb $(FIRMWARE_SIM)
	timeout $(TIMEOUT) $(FIRMWARE_SIM) \
	  -l 0x40000:$(FIRMWARE_BUILD)/fip.bin \
	  -l 0x40000000:$(FIRMWARE_BUILD)/machine.dtb \
	  -l 0x40200000:$(LINUX_BUILD)/Image $(FIRMWARE_BUILD)/bl1.elf \
	  < $(LINUX)/commands.txt > $(FIRMWARE_BUILD)/run.log
	linux/check.sh $(FIRMWARE)/expected.txt < $(FIRMWARE_BUILD)/run.log
endif

clean:
	rm -rf $(BUILD)
