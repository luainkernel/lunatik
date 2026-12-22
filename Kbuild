#
# SPDX-FileCopyrightText: (c) 2023-2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#

ifeq ($(SRCARCH), x86)
	ifdef CONFIG_X86_32
		KLIBC_ARCH := i386
		asflags-y += -D_REGPARM
	else
		KLIBC_ARCH := x86_64
	endif
else
	KLIBC_ARCH := $(ARCH)
endif

# klibc's setjmp of the kernel's word size: its mips, parisc and sparc are 32-bit
ifeq ($(filter $(KLIBC_ARCH),alpha arm arm64 i386 m68k s390 sh sparc64 x86_64 $(if $(CONFIG_64BIT),,mips parisc sparc)),)
$(error no klibc setjmp is mapped for ARCH=$(ARCH)$(if $(CONFIG_64BIT), with CONFIG_64BIT))
endif

KLIBC_USR := klibc/usr
KLIBC_INC := $(KLIBC_USR)/include/arch/$(KLIBC_ARCH)
KLIBC_LIBGCC := $(KLIBC_USR)/klibc/libgcc

LUNATIK_FLAGS := -D_LUNATIK -D_KERNEL -I$(src)/$(KLIBC_INC)

asflags-y += $(LUNATIK_FLAGS)
# setjmp.S picks its half by __thumb__, and a Thumb-2 kernel sets the mode of the assembler alone
asflags-$(CONFIG_THUMB2_KERNEL) += -mthumb
# include/ ahead of KLIBC_INC: its klibc/diverr.h stands in for klibc's, which includes <signal.h>
ccflags-y += -I$(src)/include $(LUNATIK_FLAGS) \
	-Wno-implicit-fallthrough -I$(src) -I$(src)/lua
# presence, not version: stable series took the helper with the passive namespace reference it drops
LUNATIK_SOCK_H := $(srctree)/include/net/sock.h
LUNATIK_NET_NAMESPACE_H := $(srctree)/include/net/net_namespace.h
ifneq ($(shell test -r $(LUNATIK_SOCK_H) -a -r $(LUNATIK_NET_NAMESPACE_H) && echo y),y)
$(error couldn't read $(LUNATIK_SOCK_H) or $(LUNATIK_NET_NAMESPACE_H))
endif
lunatik_declares = $(shell grep -q -w $(1) $(2) && echo y)
LUNATIK_SK_NET_REFCNT_UPGRADE := $(call lunatik_declares,sk_net_refcnt_upgrade,$(LUNATIK_SOCK_H))
LUNATIK_NET_PASSIVE_DEC := $(call lunatik_declares,net_passive_dec,$(LUNATIK_NET_NAMESPACE_H))
ccflags-y += $(if $(LUNATIK_SK_NET_REFCNT_UPGRADE),-DLUNATIK_SK_NET_REFCNT_UPGRADE) \
	$(if $(LUNATIK_NET_PASSIVE_DEC),-DLUNATIK_NET_PASSIVE_DEC)
subdir-ccflags-y += $(ccflags-y)

obj-$(CONFIG_LUNATIK) += lunatik.o

lunatik-objs += lua/lapi.o lua/lcode.o lua/lctype.o lua/ldebug.o lua/ldo.o \
	lua/ldump.o lua/lfunc.o lua/lgc.o lua/llex.o lua/lmem.o \
	lua/lobject.o lua/lopcodes.o lua/lparser.o lua/lstate.o \
	lua/lstring.o lua/ltable.o lua/ltm.o \
	lua/lundump.o lua/lvm.o lua/lzio.o lua/lauxlib.o lua/lbaselib.o \
	lua/lcorolib.o lua/ldblib.o lua/lstrlib.o \
	lua/ltablib.o lua/lutf8lib.o lua/lmathlib.o lua/liolib.o lua/linit.o \
	lua/loadlib.o $(KLIBC_USR)/klibc/arch/$(KLIBC_ARCH)/setjmp.o \
	lunatik_aux.o lunatik_obj.o lunatik_val.o lunatik_core.o lunatik_percpu.o lunatik_defer.o \
	lunatik_fs.o

ifeq ($(CONFIG_64BIT),)
# a helper the kernel exports is the kernel's: lunatik.ko links and exports klibc's for the others
LUNATIK_LIBGCC := $(filter-out $(shell awk '$$3 == "vmlinux" { print $$2 }' $(objtree)/Module.symvers 2>/dev/null), \
	__udivmoddi4 __divdi3 __udivdi3 __moddi3 __umoddi3)
# lunatik_libgcc.c defines __moddi3 itself
lunatik-objs += $(patsubst %,$(KLIBC_LIBGCC)/%.o,$(filter-out __moddi3,$(LUNATIK_LIBGCC))) lunatik_libgcc.o
CFLAGS_lunatik_libgcc.o += $(LUNATIK_LIBGCC:__%=-DLUNATIK_LIBGCC_%)
endif

obj-$(CONFIG_LUNATIK_RUN) += lunatik_run.o
obj-y += lib/

