#
# SPDX-FileCopyrightText: (c) 2023-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#

KERNEL_RELEASE ?= ${shell uname -r}
MODULES_PATH := /lib/modules
MODULES_RELEASE_PATH := ${MODULES_PATH}/${KERNEL_RELEASE}
BTF_INSTALL_PATH = ${MODULES_RELEASE_PATH}/build
MODULES_BUILD_PATH ?= ${BTF_INSTALL_PATH}
MODULES_INSTALL_PATH := ${MODULES_RELEASE_PATH}/kernel
SCRIPTS_INSTALL_PATH := ${MODULES_PATH}/lua
INCLUDE_PATH := ${MODULES_BUILD_PATH}/include

LUA ?= lua5.5
LUA_PATH = $(shell $(LUA) -E -e 'print(package.path:match("([^;]*)/%?%.lua;"))')

LUNATIK_INSTALL_PATH = /usr/local/sbin
LUNATIK_EBPF_INSTALL_PATH = /usr/local/lib/bpf/lunatik
LUAEBPF_OBJECTS_INSTALL_PATH = /usr/local/lib/bpf/luaebpf
LUNATIK_TESTS_INSTALL_PATH = /usr/local/share/lunatik/tests
MOONTASTIK_RELEASE ?= v2.0.0
LUA_API = lua/lua.h lua/lauxlib.h lua/lualib.h
RM = rm -f
MKDIR = mkdir -p -m 0755
LN = ln -sf
DOC_TAGS ?= ${shell git tag --points-at HEAD --list 'v*' 2>/dev/null}
INSTALL = install -o root -g root

# luaebpf builds from this tree's mounts, since git submodule update --init leaves its own empty
LUAEBPF_MOUNTS := CRATER=${CURDIR}/crater LUNATIC_LUA=${CURDIR}/lua LUNATIC_LUAC=${CURDIR}/luac

# a program file's object goes under LUAEBPF_OBJECTS_INSTALL_PATH at its script's path, where `lunatik run <script>` looks for it;
# the compiler reads the context's layout from the running kernel's BTF, so a kernel that publishes none, or an
# install for another release, gets no object
define INSTALL_BPF
	[ ! -r /sys/kernel/btf/vmlinux ] || [ "${KERNEL_RELEASE}" != "$$(uname -r)" ] || for f in $(1); do case "$$f" in \
		*.bpf.lua) ${MKDIR} $(2) && ${LUNATIK_INSTALL_PATH}/lunatik bpf -o $(2)/$$(basename $$f .lua).o $$f || exit 1;; \
	esac; done
endef

# a directory's kernel scripts, not its program files: a program file's body runs on the host, never under
# the kernel's require
LUA_SCRIPTS = $$(ls $(1)/*.lua 2>/dev/null | grep -v '\.bpf\.lua$$')

# BYTECODE=1 installs kernel Lua scripts as stripped chunks, under their .lua names
define INSTALL_LUA
	${INSTALL} -m 0644 $(1) $(2) \
	$(if $(filter 1,$(BYTECODE)),&& for f in $(1); do ${LUNATIC} -s -o $(2)/$$(basename $$f) $(2)/$$(basename $$f) || exit 1; done)
endef

CONFIG_LUNATIK ?= m
CONFIG_LUNATIK_RUN ?= m

# Order matters: modules are loaded left-to-right and unloaded right-to-left (rmmod).
# A module must appear AFTER all modules it depends on (e.g. SKB before NETFILTER).
LUNATIK_MODULES := DEVICE LINUX NOTIFIER SOCKET NETLINK RCU TASK THREAD DATA SET PROBE SYSCALL XDP FIFO \
	SKB TC NETFILTER COMPLETION CRYPTO CPU HID SIGNAL BYTEORDER DARKEN BPF SCX FSNOTIFY

$(foreach c,$(LUNATIK_MODULES),\
	$(eval CONFIG_LUNATIK_$(c) ?= m))

# disable modules here, e.g.:
# CONFIG_LUNATIK_SYSCALL := n

LUNATIK_CONFIG_MODULES := \
	$(foreach c,$(LUNATIK_MODULES),CONFIG_LUNATIK_$(c)=$(CONFIG_LUNATIK_$(c)))

LUNATIK_CONFIG_FLAGS := CONFIG_LUNATIK=$(CONFIG_LUNATIK) \
	CONFIG_LUNATIK_RUN=$(CONFIG_LUNATIK_RUN) $(LUNATIK_CONFIG_MODULES)

LUNATIK_MODULES := \
	$(foreach c,$(LUNATIK_MODULES),\
		$(if $(filter y m,$(CONFIG_LUNATIK_$(c))),$(c)))

AUTOGEN_STAMP := autogen/.stamp
AUTOGEN_CONFIG := autogen/.config
AUTOGEN_KEY := $(KERNEL_RELEASE)|$(LUNATIK_MODULES)

.PHONY: all clean install uninstall autogen doc-site doc-stubs FORCE \
	scripts_install scripts_uninstall \
	modules_install modules_uninstall btf_install \
	examples_install examples_uninstall \
	tests_install tests_uninstall \
	ebpf ebpf_install ebpf_uninstall

all: lunatik_sym.h include/lunatik_prefix.h autogen
	${MAKE} -C ${MODULES_BUILD_PATH} M=${CURDIR} $(LUNATIK_CONFIG_FLAGS)
	${MAKE} -C luaebpf ${LUAEBPF_MOUNTS}

# -include, since the site builds an older release's tree with this file, one with no crater/lunatic/Makefile
-include crater/lunatic/Makefile
all: ${LUNATIC}

clean:
	${MAKE} -C ${MODULES_BUILD_PATH} M=${CURDIR} clean
	${MAKE} -C luaebpf ${LUAEBPF_MOUNTS} clean
	${RM} lunatik_sym.h include/lunatik_prefix.h ${LUNATIC}
	${RM} -r lib/linux autogen

scripts_install:
	${MKDIR} ${SCRIPTS_INSTALL_PATH}
	${RM} -r ${SCRIPTS_INSTALL_PATH}/socket
	${MKDIR} ${SCRIPTS_INSTALL_PATH}/socket
	${RM} -r ${SCRIPTS_INSTALL_PATH}/netlink
	${MKDIR} ${SCRIPTS_INSTALL_PATH}/netlink
	${MKDIR} ${SCRIPTS_INSTALL_PATH}/netlink/rt
	${MKDIR} ${SCRIPTS_INSTALL_PATH}/netlink/nl80211
	${RM} -r ${SCRIPTS_INSTALL_PATH}/skb
	${RM} -r ${SCRIPTS_INSTALL_PATH}/syscall
	${MKDIR} ${SCRIPTS_INSTALL_PATH}/syscall
	${RM} -r ${SCRIPTS_INSTALL_PATH}/crypto
	${MKDIR} ${SCRIPTS_INSTALL_PATH}/crypto
	${RM} -r ${SCRIPTS_INSTALL_PATH}/bpf
	${MKDIR} ${SCRIPTS_INSTALL_PATH}/bpf
	${RM} -r ${SCRIPTS_INSTALL_PATH}/set
	${MKDIR} ${SCRIPTS_INSTALL_PATH}/set
	${RM} -r ${SCRIPTS_INSTALL_PATH}/linux
	${MKDIR} ${SCRIPTS_INSTALL_PATH}/linux
	${MKDIR} ${LUA_PATH}/lunatik
	${RM} ${SCRIPTS_INSTALL_PATH}/driver.lua
	# class and struct an older install left here would still load by the old names
	${RM} $(foreach f,class struct,${SCRIPTS_INSTALL_PATH}/$(f).lua ${SCRIPTS_INSTALL_PATH}/$(f).lua.p7s)
	${RM} -r ${SCRIPTS_INSTALL_PATH}/crater
	${MKDIR} ${SCRIPTS_INSTALL_PATH}/crater
	# source whatever BYTECODE says: the CLI's Lua reads it through the link below, and refuses a chunk lunatic writes
	${INSTALL} -m 0644 crater/lib/crater/class.lua ${SCRIPTS_INSTALL_PATH}/crater
	$(call INSTALL_LUA,lib/mailbox.lua,${SCRIPTS_INSTALL_PATH}/)
	$(call INSTALL_LUA,lib/net.lua,${SCRIPTS_INSTALL_PATH}/)
	$(call INSTALL_LUA,crater/lib/crater/struct.lua,${SCRIPTS_INSTALL_PATH}/crater)
	$(call INSTALL_LUA,lib/netlink.lua,${SCRIPTS_INSTALL_PATH}/)
	$(call INSTALL_LUA,lib/util.lua,${SCRIPTS_INSTALL_PATH}/)
	$(call INSTALL_LUA,lib/lighten.lua,${SCRIPTS_INSTALL_PATH}/)
	$(call INSTALL_LUA,lib/socket/*.lua,${SCRIPTS_INSTALL_PATH}/socket)
	$(call INSTALL_LUA,lib/netlink/*.lua,${SCRIPTS_INSTALL_PATH}/netlink)
	$(call INSTALL_LUA,lib/netlink/rt/*.lua,${SCRIPTS_INSTALL_PATH}/netlink/rt)
	$(call INSTALL_LUA,lib/netlink/nl80211/*.lua,${SCRIPTS_INSTALL_PATH}/netlink/nl80211)
	$(call INSTALL_LUA,lib/syscall/*.lua,${SCRIPTS_INSTALL_PATH}/syscall)
	$(call INSTALL_LUA,lib/crypto/*.lua,${SCRIPTS_INSTALL_PATH}/crypto)
	$(call INSTALL_LUA,lib/bpf/*.lua,${SCRIPTS_INSTALL_PATH}/bpf)
	$(call INSTALL_LUA,lib/set/*.lua,${SCRIPTS_INSTALL_PATH}/set)
	# NOTE: `lib/linux/` exists only as LDoc stubs (see doc-stubs); never install it.
	$(call INSTALL_LUA,autogen/linux/*.lua,${SCRIPTS_INSTALL_PATH}/linux)
	${RM} -r ${SCRIPTS_INSTALL_PATH}/lunatik # last, so an install that stops earlier keeps the CLI's library
	${MKDIR} ${SCRIPTS_INSTALL_PATH}/lunatik
	$(call INSTALL_LUA,lib/lunatik/*.lua,${SCRIPTS_INSTALL_PATH}/lunatik)
	${INSTALL} -m 0644 autogen/lunatik/*.lua ${SCRIPTS_INSTALL_PATH}/lunatik
	${LN} ${SCRIPTS_INSTALL_PATH}/lunatik/config.lua ${LUA_PATH}/lunatik/config.lua
	${LN} ${SCRIPTS_INSTALL_PATH}/crater/class.lua ${LUA_PATH}/lunatik/class.lua
	${INSTALL} -m 0644 bin/modules.lua ${LUA_PATH}/lunatik/modules.lua
	${MKDIR} ${LUA_PATH}/crater
	${INSTALL} -m 0644 crater/lib/crater/*.lua ${LUA_PATH}/crater/
	${INSTALL} -D -m 0755 bin/lunatik ${LUNATIK_INSTALL_PATH}/lunatik
	${RM} ${LUA_PATH}/lunatik/links.lua # an older install's CLI requires it until the line above replaces it
	${INSTALL} -D -m 0755 ${LUNATIC} ${LUNATIK_INSTALL_PATH}/lunatic
	${MKDIR} ${LUAEBPF_OBJECTS_INSTALL_PATH} # lunatik bpf -o writes here by hand, and INSTALL_BPF makes it only where it compiles
	${MAKE} -C luaebpf ${LUAEBPF_MOUNTS} install

scripts_uninstall:
	${RM} $(foreach f,driver class mailbox net struct netlink util lighten,\
		${SCRIPTS_INSTALL_PATH}/$(f).lua ${SCRIPTS_INSTALL_PATH}/$(f).lua.p7s)
	${RM} -r ${SCRIPTS_INSTALL_PATH}/lunatik
	${RM} -r ${SCRIPTS_INSTALL_PATH}/crater
	${RM} -r ${SCRIPTS_INSTALL_PATH}/socket
	${RM} -r ${SCRIPTS_INSTALL_PATH}/netlink
	${RM} -r ${SCRIPTS_INSTALL_PATH}/skb
	${RM} -r ${SCRIPTS_INSTALL_PATH}/syscall
	${RM} -r ${SCRIPTS_INSTALL_PATH}/crypto
	${RM} -r ${SCRIPTS_INSTALL_PATH}/bpf
	${RM} -r ${SCRIPTS_INSTALL_PATH}/set
	${RM} -r ${SCRIPTS_INSTALL_PATH}/linux
	${RM} ${LUNATIK_INSTALL_PATH}/lunatik ${LUNATIK_INSTALL_PATH}/lunatic
	${RM} -r ${LUA_PATH}/lunatik ${LUA_PATH}/crater
	${MAKE} -C luaebpf ${LUAEBPF_MOUNTS} uninstall

# the running kernel's BTF, which vmlinux.h dumps, carries the sched_ext types only with sched_ext
SCHED_EXT := $(wildcard /sys/kernel/sched_ext)

ebpf:
	$(if ${SCHED_EXT},${MAKE} -C examples/workload)

ebpf_install:
	${MKDIR} ${LUNATIK_EBPF_INSTALL_PATH}
	$(if ${SCHED_EXT},${INSTALL} -m 0644 examples/workload/scheduler.o ${LUNATIK_EBPF_INSTALL_PATH}/)

ebpf_uninstall:
	${RM} -r ${LUNATIK_EBPF_INSTALL_PATH}

EXAMPLE_DIRS := $(patsubst examples/%/,%,$(wildcard examples/*/))

examples_install:
	${RM} -r ${SCRIPTS_INSTALL_PATH}/examples ${LUAEBPF_OBJECTS_INSTALL_PATH}/examples
	${MKDIR} ${SCRIPTS_INSTALL_PATH}/examples/common
	# source whatever BYTECODE says: a program file calls its functions, which the compiler reads in no stripped chunk
	${INSTALL} -m 0644 examples/common/*.lua ${SCRIPTS_INSTALL_PATH}/examples/common
	for d in $(filter-out common,$(EXAMPLE_DIRS)); do \
		${MKDIR} ${SCRIPTS_INSTALL_PATH}/examples/$$d || exit 1; \
		lua=$(call LUA_SCRIPTS,examples/$$d); \
		$(call INSTALL_LUA,$$lua,${SCRIPTS_INSTALL_PATH}/examples/$$d) || exit 1; \
		$(call INSTALL_BPF,examples/$$d/*.lua,${LUAEBPF_OBJECTS_INSTALL_PATH}/examples/$$d); \
	done

examples_uninstall:
	${RM} -r ${SCRIPTS_INSTALL_PATH}/examples
	${RM} -r ${LUAEBPF_OBJECTS_INSTALL_PATH}/examples

# Flat test subdirs follow the pattern `.sh -> TESTS/<x>, .lua -> SCRIPTS/tests/<x>`.
# `socket/` is nested (unix/ underneath) and handled separately below.
TEST_DIRS := $(filter-out socket,$(patsubst tests/%/.,%,$(wildcard tests/*/.))) # tests/*/ matches a link to a file too
TEST_PEERS := $(filter-out %.bpf.c,$(wildcard tests/*/*.c tests/*/*/*.c))

tests_install:
	${RM} -r ${SCRIPTS_INSTALL_PATH}/tests ${LUNATIK_TESTS_INSTALL_PATH} ${LUAEBPF_OBJECTS_INSTALL_PATH}/tests
	${MKDIR} ${LUNATIK_TESTS_INSTALL_PATH}
	${INSTALL} -m 0755 tests/run.sh ${LUNATIK_TESTS_INSTALL_PATH}
	${INSTALL} -m 0644 tests/lib.sh tests/netns.sh ${LUNATIK_TESTS_INSTALL_PATH}
	${MKDIR} ${SCRIPTS_INSTALL_PATH}/tests
	${INSTALL} -m 0644 tests/lib.lua ${SCRIPTS_INSTALL_PATH}/tests
	for d in $(TEST_DIRS); do \
		${MKDIR} ${LUNATIK_TESTS_INSTALL_PATH}/$$d ${SCRIPTS_INSTALL_PATH}/tests/$$d || exit 1; \
		${INSTALL} -m 0755 tests/$$d/*.sh ${LUNATIK_TESTS_INSTALL_PATH}/$$d || exit 1; \
		lua=$(call LUA_SCRIPTS,tests/$$d); \
		[ -z "$$lua" ] || ${INSTALL} -m 0644 $$lua ${SCRIPTS_INSTALL_PATH}/tests/$$d || exit 1; \
	done
	${INSTALL} -m 0644 tests/xdp/Makefile tests/xdp/*.bpf.c ${LUNATIK_TESTS_INSTALL_PATH}/xdp
	${INSTALL} -m 0644 tests/tc/Makefile tests/tc/*.bpf.c ${LUNATIK_TESTS_INSTALL_PATH}/tc
	${INSTALL} -m 0644 tests/scx/Makefile tests/scx/*.bpf.c tests/scx/*.bpf.h ${LUNATIK_TESTS_INSTALL_PATH}/scx
	${INSTALL} -m 0644 tests/fifo/Makefile tests/fifo/*.bpf.c ${LUNATIK_TESTS_INSTALL_PATH}/fifo
	${INSTALL} -m 0644 tests/bpf/Makefile tests/bpf/*.bpf.c ${LUNATIK_TESTS_INSTALL_PATH}/bpf
	${INSTALL} -m 0644 tests/luaebpf/*.bpf.lua ${LUNATIK_TESTS_INSTALL_PATH}/luaebpf
	${INSTALL} -m 0755 tools/shade.sh ${LUNATIK_TESTS_INSTALL_PATH}/darken
	${MKDIR} ${LUNATIK_TESTS_INSTALL_PATH}/socket/unix ${SCRIPTS_INSTALL_PATH}/tests/socket/unix
	${INSTALL} -m 0755 tests/socket/*.sh ${LUNATIK_TESTS_INSTALL_PATH}/socket
	${INSTALL} -m 0644 tests/socket/*.lua ${SCRIPTS_INSTALL_PATH}/tests/socket
	${INSTALL} -m 0755 tests/socket/unix/*.sh ${LUNATIK_TESTS_INSTALL_PATH}/socket/unix
	${INSTALL} -m 0644 tests/socket/unix/*.lua ${SCRIPTS_INSTALL_PATH}/tests/socket/unix
	for f in $(TEST_PEERS); do ${INSTALL} -m 0644 $$f ${LUNATIK_TESTS_INSTALL_PATH}/$${f#tests/} || exit 1; done
	${MAKE} -C luaebpf ${LUAEBPF_MOUNTS} tests_install
	# a luaebpf case compiles its own program files, and one of them into an object the verifier rejects too
	for d in $(filter-out luaebpf,$(TEST_DIRS)); do \
		$(call INSTALL_BPF,tests/$$d/*.lua,${LUAEBPF_OBJECTS_INSTALL_PATH}/tests/$$d); \
	done

tests_uninstall:
	${RM} -r ${SCRIPTS_INSTALL_PATH}/tests
	${RM} -r ${LUNATIK_TESTS_INSTALL_PATH}
	${RM} -r ${LUAEBPF_OBJECTS_INSTALL_PATH}/tests
	${MAKE} -C luaebpf ${LUAEBPF_MOUNTS} tests_uninstall

modules_install:
	${RM} -r ${MODULES_INSTALL_PATH}/lunatik
	${MKDIR} ${MODULES_INSTALL_PATH}/lunatik
	${INSTALL} -m 0644 $$(sed 's/\.o$$/.ko/' modules.order) ${MODULES_INSTALL_PATH}/lunatik

# the running kernel's BTF is the base of the modules' BTF on that kernel alone
btf_install:
	@[ "${KERNEL_RELEASE}" = "$$(uname -r)" ] || { echo "btf_install: /sys/kernel/btf/vmlinux is $$(uname -r)'s, not ${KERNEL_RELEASE}'s" >&2; exit 1; }
	cp /sys/kernel/btf/vmlinux ${BTF_INSTALL_PATH}

modules_uninstall:
	${RM} -r ${MODULES_INSTALL_PATH}/lunatik

# the program files of examples_install and tests_install compile with the CLI scripts_install writes
install: scripts_install modules_install
	${MAKE} examples_install tests_install
	depmod -a ${KERNEL_RELEASE}

uninstall: scripts_uninstall modules_uninstall examples_uninstall tests_uninstall
	depmod -a ${KERNEL_RELEASE}

lunatik_sym.h: $(LUA_API) tools/gensymbols.sh
	${shell CC='$(CC)' ./tools/gensymbols.sh $(LUA_API) > lunatik_sym.h}

include/lunatik_prefix.h: $(LUA_API) tools/gensymbols.sh
	${shell CC='$(CC)' ./tools/gensymbols.sh -p $(LUA_API) > include/lunatik_prefix.h}

# Only rewrite .config when the key actually changes, so its mtime
# advances exactly when KERNEL_RELEASE or the enabled module set does.
$(AUTOGEN_CONFIG): FORCE
	@${MKDIR} $(@D)
	@printf '%s\n' '$(AUTOGEN_KEY)' | cmp -s - $@ 2>/dev/null || \
		printf '%s\n' '$(AUTOGEN_KEY)' > $@

$(AUTOGEN_STAMP): crater/generator/autogen.lua $(wildcard crater/generator/*) $(AUTOGEN_CONFIG)
	CC='$(CC)' "$(LUA)" crater/generator/autogen.lua "$(MODULES_BUILD_PATH)" "$(KERNEL_RELEASE)" "$(CURDIR)/autogen" \
		"lunatik $(addprefix lua,$(shell echo $(LUNATIK_MODULES) | tr A-Z a-z)) lunatik_run"
	@touch $@

autogen: $(AUTOGEN_STAMP)

FORCE:

moontastik_install_%:
	[ $* ] || (echo "usage: make moontastik_install_TARGET" ; exit 1)
	wget https://github.com/luainkernel/moontastik/releases/download/${MOONTASTIK_RELEASE}/moontastik_lua.zip -O moontastik_lua.zip
	${RM} -r moontastik_lua
	unzip moontastik_lua.zip
	cd moontastik_lua/"$*" && ./install.sh

moontastik_uninstall_%:
	[ $* ] || (echo "usage: make moontastik_uninstall_TARGET" ; exit 1)
	${RM} -r ${SCRIPTS_INSTALL_PATH}/$*

# the site builds past releases with this file, and those up to v5.2 hold the generator in autogen/
doc-stubs:
	${RM} -r lib/linux
	"$(LUA)" $(firstword $(wildcard autogen/ldoc.lua) crater/generator/ldoc.lua) lib/linux

# DOC_RELEASES lists the release tags the site serves, latest first, for the header's version switch
doc-site: doc-stubs
	${RM} -r site
	printf '%s\n' ${DOC_TAGS} > doc/.tags
	printf '%s\n' ${DOC_RELEASES} > doc/.releases
	ldoc -d site . # an older release's config.ld names doc, which -d overrides
	${RM} doc/.tags doc/.releases
	cp crater/doc/style/site.js site/site.js
	cp -r crater/doc/style/fonts site/
	"$(LUA)" crater/doc/style/search.lua site

