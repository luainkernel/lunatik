#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# A mark's handle is in the registry before the kernel is asked for the mark, so
# an insert that fails for lack of memory fails with no mark placed.
#
# order.lua creates a device whose read takes the next of six steps and returns
# "done" or the error it raised. Kprobes on fsnotify_add_mark and on
# lunatik_lua_rawsetp, the core's symbol for the lua_rawsetp that writes the
# registry, are read in the order they ran over each read, between the write of
# the device's open and the one of its release:
#
# - watch:mark writes the handle and then adds the mark;
# - mark:mask adds the mark again and writes nothing, as the handle stays;
# - a second watch:mark of the file writes the handle, is refused by the kernel
#   with EEXIST and drops the handle;
# - a watch:mark of a path that is not there writes the handle, adds no mark and
#   drops the handle;
# - mark:mask, once the shell moved the file away, adds no mark and drops the
#   handle;
# - the stop of a mark placed as the script loaded drops the handle.
#
# The order is read and no allocation is failed: the runtime is a process one,
# whose allocations fall back to vmalloc. Skips where one of the two functions
# cannot be probed.
#
# Usage: sudo bash tests/fsnotify/order.sh

SCRIPT="tests/fsnotify/order"
SCRATCH="/tmp/lunatik-fsnotify"
TRIGGER="/dev/fsnotify_order"
GROUP="lunatik_fsnotify_order"
WRITTEN="lunatik_lua_rawsetp"
ADDED="fsnotify_add_mark"
DROPPED="$WRITTEN $WRITTEN" # a step that fails clears two registry keys, a write each; a stop clears one

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" 2>/dev/null
	kprobe_remove "$GROUP/$WRITTEN"
	kprobe_remove "$GROUP/$ADDED"
	rm -rf "$SCRATCH"
}
trap cleanup EXIT
cleanup

# step <outcome> <order> <description>: the next step ends in <outcome>, with <order> between the
# writes of the device's open and release
step() {
	local outcome order
	: > "$TRACING/instances/$GROUP/trace"
	outcome=$(cat "$TRIGGER")
	order=$(kprobe_order "$GROUP")
	[ "$outcome" = "$1" ] || fail "$3: the step ended in '$outcome', not in '$1'"
	[ "$order" = "$WRITTEN $2 $WRITTEN" ] || fail "$3: ran $order"
	ktap_pass "$3"
}

mkdir -p -m 0700 "$SCRATCH"
: > "$SCRATCH/watched"

ktap_header
ktap_plan 7

mark_dmesg
run_script "$SCRIPT"
[ -c "$TRIGGER" ] || fail "the script's device $TRIGGER did not appear"
for symbol in "$WRITTEN" "$ADDED"; do
	kprobe_place "$GROUP/$symbol" "$symbol" || skip_script "fsnotify/order: couldn't place a kprobe on $symbol"
done

step done "$WRITTEN $ADDED" "a mark's handle is registered before the kernel is asked for the mark"
step done "$ADDED" "a mark whose mask is set keeps its handle registered"
step EEXIST "$WRITTEN $ADDED $DROPPED" "a mark the kernel refuses leaves no handle registered"
step ENOENT "$WRITTEN $DROPPED" "a mark on a path that does not resolve leaves no handle registered"
mv "$SCRATCH/watched" "$SCRATCH/moved"
step ENOENT "$DROPPED" "a mark whose mask cannot be set leaves no handle registered"
step done "$WRITTEN" "a stopped mark leaves no handle registered"

lunatik stop "$SCRIPT" > /dev/null
check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

