// Boots a Linux kernel in a virtual machine of KVM with one processor, a GICv3,
// and the transmitter of a PL011 serial port, at the addresses of guest.dts.
//
// Usage: monitor IMAGE DTB

#include <errno.h>
#include <fcntl.h>
#include <linux/kvm.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

#define RAM_BASE 0x40000000ul
#define RAM_SIZE 0x06000000ul
// The place of the device tree in the RAM, which is after the kernel.
#define DTB_OFFSET 0x04000000ul
#define DTB_SIZE 0x10000ul
#define GICD_BASE 0x08000000ul
#define GICR_BASE 0x080a0000ul
#define UART_BASE 0x09000000ul
#define UART_SIZE 0x1000ul

static int check(int result, const char *what) {
  if (result < 0) {
    fprintf(stderr, "monitor: %s: %s\n", what, strerror(errno));
    exit(1);
  }
  return result;
}

static void read_file(const char *path, char *to, size_t size) {
  int file = check(open(path, O_RDONLY), path);
  size_t length = 0;
  ssize_t n;
  while ((n = read(file, to + length, size - length)) > 0)
    length += (size_t)n;
  check((int)n, path);
  if (length == size) {
    fprintf(stderr, "monitor: %s is too large\n", path);
    exit(1);
  }
  close(file);
}

static void set_register(int cpu, uint64_t offset, uint64_t value) {
  struct kvm_one_reg reg = {
      .id = KVM_REG_ARM64 | KVM_REG_SIZE_U64 | KVM_REG_ARM_CORE |
            offset / sizeof(uint32_t),
      .addr = (uintptr_t)&value,
  };
  check(ioctl(cpu, KVM_SET_ONE_REG, &reg), "KVM_SET_ONE_REG");
}

static void create_gic(int machine) {
  struct kvm_create_device device = {.type = KVM_DEV_TYPE_ARM_VGIC_V3};
  check(ioctl(machine, KVM_CREATE_DEVICE, &device), "KVM_CREATE_DEVICE");
  uint64_t distributor = GICD_BASE, redistributor = GICR_BASE;
  uint32_t interrupts = 64;
  const struct kvm_device_attr attributes[] = {
      {.group = KVM_DEV_ARM_VGIC_GRP_ADDR,
       .attr = KVM_VGIC_V3_ADDR_TYPE_DIST,
       .addr = (uintptr_t)&distributor},
      {.group = KVM_DEV_ARM_VGIC_GRP_ADDR,
       .attr = KVM_VGIC_V3_ADDR_TYPE_REDIST,
       .addr = (uintptr_t)&redistributor},
      {.group = KVM_DEV_ARM_VGIC_GRP_NR_IRQS, .addr = (uintptr_t)&interrupts},
      {.group = KVM_DEV_ARM_VGIC_GRP_CTRL, .attr = KVM_DEV_ARM_VGIC_CTRL_INIT},
  };
  for (size_t i = 0; i < sizeof attributes / sizeof *attributes; ++i)
    check(ioctl(device.fd, KVM_SET_DEVICE_ATTR, &attributes[i]),
          "KVM_SET_DEVICE_ATTR");
}

// Returns the value of a register of the serial port, which is always ready to
// transmit and has nothing to receive.
static uint32_t read_uart(uint64_t offset) {
  static const uint8_t identification[] = {0x11, 0x10, 0x34, 0x00,
                                           0x0d, 0xf0, 0x05, 0xb1};
  if (offset == 0x18)
    return 0x90;
  return offset >= 0xfe0 ? identification[(offset - 0xfe0) / 4] : 0;
}

static void access_device(struct kvm_run *run) {
  uint64_t offset = run->mmio.phys_addr - UART_BASE;
  if (offset >= UART_SIZE) {
    fprintf(stderr, "monitor: an access to 0x%llx\n",
            (unsigned long long)run->mmio.phys_addr);
    exit(1);
  }
  if (!run->mmio.is_write) {
    uint32_t value = read_uart(offset);
    memset(run->mmio.data, 0, sizeof run->mmio.data);
    memcpy(run->mmio.data, &value, sizeof value);
  } else if (offset == 0) {
    putchar(run->mmio.data[0]);
    fflush(stdout);
  }
}

int main(int argc, char **argv) {
  if (argc != 3) {
    fprintf(stderr, "usage: monitor IMAGE DTB\n");
    return 1;
  }
  int kvm = check(open("/dev/kvm", O_RDWR), "/dev/kvm");
  int machine = check(ioctl(kvm, KVM_CREATE_VM, 0), "KVM_CREATE_VM");
  char *ram = mmap(NULL, RAM_SIZE, PROT_READ | PROT_WRITE,
                   MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  check(ram == MAP_FAILED ? -1 : 0, "mmap");
  read_file(argv[1], ram, DTB_OFFSET);
  read_file(argv[2], ram + DTB_OFFSET, DTB_SIZE);
  struct kvm_userspace_memory_region region = {.guest_phys_addr = RAM_BASE,
                                               .memory_size = RAM_SIZE,
                                               .userspace_addr =
                                                   (uintptr_t)ram};
  check(ioctl(machine, KVM_SET_USER_MEMORY_REGION, &region),
        "KVM_SET_USER_MEMORY_REGION");

  int cpu = check(ioctl(machine, KVM_CREATE_VCPU, 0), "KVM_CREATE_VCPU");
  create_gic(machine);
  struct kvm_vcpu_init init;
  check(ioctl(machine, KVM_ARM_PREFERRED_TARGET, &init),
        "KVM_ARM_PREFERRED_TARGET");
  init.features[0] |= 1 << KVM_ARM_VCPU_PSCI_0_2;
  check(ioctl(cpu, KVM_ARM_VCPU_INIT, &init), "KVM_ARM_VCPU_INIT");
  set_register(cpu, offsetof(struct kvm_regs, regs.regs[0]),
               RAM_BASE + DTB_OFFSET);
  set_register(cpu, offsetof(struct kvm_regs, regs.pc), RAM_BASE);

  int size =
      check(ioctl(kvm, KVM_GET_VCPU_MMAP_SIZE, 0), "KVM_GET_VCPU_MMAP_SIZE");
  struct kvm_run *run =
      mmap(NULL, (size_t)size, PROT_READ | PROT_WRITE, MAP_SHARED, cpu, 0);
  check(run == MAP_FAILED ? -1 : 0, "mmap");
  for (;;) {
    if (ioctl(cpu, KVM_RUN, 0) < 0 && errno != EINTR)
      check(-1, "KVM_RUN");
    if (run->exit_reason == KVM_EXIT_MMIO) {
      access_device(run);
    } else if (run->exit_reason == KVM_EXIT_SYSTEM_EVENT &&
               run->system_event.type == KVM_SYSTEM_EVENT_SHUTDOWN) {
      printf("monitor: the virtual machine powered off\n");
      return 0;
    } else if (run->exit_reason != KVM_EXIT_INTR) {
      fprintf(stderr, "monitor: exit %u\n", run->exit_reason);
      return 1;
    }
  }
}
