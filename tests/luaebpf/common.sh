#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Helpers the luaebpf cases share: the toolchain check that turns a missing tool into a skip, the
# compile into a scratch directory, the object put where `lunatik run` looks for it, the device the
# cases attach to and what a refused `lunatik run` may not leave behind.
# Source this file, and tests/lib.sh, from each case.

# the program files install beside the cases, out of the tree the kernel's require reads
LUAEBPF_SRC=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
LUAEBPF_SCRIPTS=/lib/modules/lua/tests/luaebpf
LUAEBPF_OBJECTS=/usr/local/lib/bpf/luaebpf/tests/luaebpf
LUAEBPF_PINS=/sys/fs/bpf/luaebpf
LUAEBPF_ROOT=/sys/fs/bpf/lunatik/tests/luaebpf
LUAEBPF_DEV=luaebpf0
LUAEBPF_PEER=luaebpf1
LUAEBPF_WORK=
# the scripts a case runs, which the cleanup stops; set before luaebpf_start
LUAEBPF_RUNS=

cleanup() {
	local name
	for name in $LUAEBPF_RUNS; do
		lunatik stop "tests/luaebpf/$name" > /dev/null 2>&1
	done
	rm -rf "$LUAEBPF_PINS" "$LUAEBPF_ROOT" "$LUAEBPF_OBJECTS"
	ip link del "$LUAEBPF_DEV" 2>/dev/null
	[ -n "$LUAEBPF_WORK" ] && rm -rf "$LUAEBPF_WORK"
	return 0
}

# why the case cannot run, or nothing at all
luaebpf_reason() {
	command -v lunatic  >/dev/null || { echo "lunatic is not installed; run make and make install"; return; }
	command -v bpftool  >/dev/null || { echo "bpftool is not installed"; return; }
	mountpoint -q /sys/fs/bpf      || { echo "/sys/fs/bpf is not mounted"; return; }
	[ -r /sys/kernel/btf/vmlinux ] || { echo "the kernel publishes no BTF"; return; }
	[ -r "$LUAEBPF_SRC/loader.bpf.lua" ] || { echo "the program files are not installed"; return; }
}

# luaebpf_start <plan>: the plan, the skips a missing tool turns every case into, and a scratch
# directory of its own
luaebpf_start() {
	local reason
	ktap_header
	ktap_plan "$1"
	reason=$(luaebpf_reason)
	if [ -n "$reason" ]; then
		skip_script "luaebpf: $reason"
	fi
	cleanup
	LUAEBPF_WORK=$(mktemp -d)
	mkdir -p "$LUAEBPF_PINS"
	mark_dmesg
}

# compiles an installed program file into the scratch directory
luaebpf_compile() {
	local name="$1"
	( cd "$LUAEBPF_WORK" && LUAEBPF_DROP="${2:-}" \
		lunatik bpf -o "$LUAEBPF_WORK/$name.bpf.o" "$LUAEBPF_SRC/$name.bpf.lua" ) 2>&1
}

# `make install` compiles no program file of this suite, so a case puts its own object
# where `lunatik run` looks for it, at the script's path under /usr/local/lib/bpf/luaebpf
luaebpf_stage() {
	luaebpf_compile "$@" && mkdir -p "$LUAEBPF_OBJECTS" && cp "$LUAEBPF_WORK/$1.bpf.o" "$LUAEBPF_OBJECTS/"
}

# a veth pair of the suite's own, so a case never races tests/xdp on lunatik0
luaebpf_device() {
	ip link add "$LUAEBPF_DEV" type veth peer name "$LUAEBPF_PEER" || return 1
	ip link set "$LUAEBPF_DEV" up && ip link set "$LUAEBPF_PEER" up
}

# the id of the program a device carries by XDP or by tcx, $LUAEBPF_DEV unless one is named, or
# nothing; bpftool prints an XDP program as `driver id` and a tcx one as `prog_id`
luaebpf_attached() {
	bpftool net show dev "${1:-$LUAEBPF_DEV}" | grep -oP '(driver id|prog_id) \K[0-9]+'
}

# what a refused run may not leave behind
luaebpf_residue() {
	local left=
	[ -d "$LUAEBPF_ROOT/$1" ] && left="$left a pin root"
	lunatik list | grep -qxF "tests/luaebpf/$1" && left="$left a runtime"
	[ -n "$(luaebpf_attached)" ] && left="$left a program on $LUAEBPF_DEV"
	echo "$left"
}

# luaebpf_undone <title> <name> <status> <pattern> [<option>...]: the run of tests/luaebpf/<name>
# exits <status> with a message matching <pattern> and leaves nothing behind. The teardown runs
# before the checks, so a failing row leaves the next one a clean device.
luaebpf_undone() {
	local title="$1" name="$2" expected="$3" pattern="$4" output status left
	shift 4
	output=$(lunatik run "$@" "tests/luaebpf/$name" 2>&1)
	status=$?
	left=$(luaebpf_residue "$name")
	lunatik stop "tests/luaebpf/$name" > /dev/null 2>&1
	if [ "$status" -ne "$expected" ]; then
		comment "the run exited $status, not $expected"
	elif ! grep -qE "$pattern" <<< "$output"; then
		comment "the message does not match '$pattern'"
	elif [ -n "$left" ]; then
		comment "the run left$left"
	else
		ktap_pass "luaebpf: $title"
		return 0
	fi
	comment "$output"
	ktap_fail "luaebpf: $title"
	return 1
}

