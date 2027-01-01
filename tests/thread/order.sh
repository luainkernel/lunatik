#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# thread.run puts the thread in the registry before it asks the kernel to create
# it, so an insert that fails for lack of memory fails with no thread running.
#
# order.lua creates a device. Each read of it runs the next of four steps, one
# thread.run each, and returns "done" or the error that call raised. Two kprobes
# are read in the order the reader's task ran them: one on lunatik_lua_rawsetp, the
# core's symbol for the lua_rawsetp that writes the registry, and one on
# kthread_create_on_node, which creates the thread. The device's open and its
# release write the registry too, so each step's own calls come between those two
# writes:
#
# - a thread.run that starts a thread writes the registry, then creates the thread;
# - one whose arguments do not fit in its runtime's stack writes the registry,
#   creates no thread, and writes the registry again to take the thread out. The
#   runtime is suspended with as many arguments already on its stack, and
#   LUAI_MAXSTACK, the limit of a Lua stack, has room for them once and not twice;
# - one on a stopped runtime does the same as the second;
# - one that waits for the lock of the first step's runtime, which that step's
#   thread holds, writes the registry, creates no thread and, once the reader's
#   task is killed, takes the thread out with two writes, as this failure clears
#   two registry keys where the other two clear one.
#
# The test reads the order rather than make the insert fail, since the allocations
# of a process runtime, as this one is, fall back to vmalloc and are hard to fail.
# No case covers taking the thread out after the kernel fails to create it, as
# nothing here makes the kernel fail. Skips where one of the two functions cannot be
# probed.
#
# Usage: sudo bash tests/thread/order.sh

SCRIPT="tests/thread/order"
TRIGGER="/dev/thread_order"
GROUP="lunatik_thread_order"
WRITTEN="lunatik_lua_rawsetp"
CREATED="kthread_create_on_node"
DROPPED="$WRITTEN $WRITTEN" # the killed thread.run clears two registry keys, a write each
PATIENCE=3 # seconds a step has before its reader is killed

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" > /dev/null 2>&1
	kprobe_remove "$GROUP/$WRITTEN"
	kprobe_remove "$GROUP/$CREATED"
}
trap cleanup EXIT
cleanup

# step <outcome> <order> <description>: the next step's read gives what the pattern <outcome> matches,
# nothing where it is killed, with <order> between the writes of the device's open and release
step() {
	local outcome order
	: > "$TRACING/instances/$GROUP/trace"
	# --foreground keeps timeout out of the kill, so it waits for cat, whose exit releases the device
	outcome=$(timeout --foreground -s KILL "$PATIENCE" cat "$TRIGGER")
	order=$(kprobe_order "$GROUP")
	[[ "$outcome" == $1 ]] || fail "$3: the step ended in '$outcome', not in '$1'"
	[ "$order" = "$WRITTEN $2 $WRITTEN" ] || fail "$3: ran $order"
	ktap_pass "$3"
}

ktap_header
ktap_plan 5

mark_dmesg
run_script "$SCRIPT"
[ -c "$TRIGGER" ] || fail "the script's device $TRIGGER did not appear"
for symbol in "$WRITTEN" "$CREATED"; do
	kprobe_place "$GROUP/$symbol" "$symbol" &&
		echo 'comm == "cat"' > "$TRACING/instances/$GROUP/events/$GROUP/$symbol/filter" ||
		skip_script "thread/order: couldn't place a kprobe on $symbol"
done

step done "$WRITTEN $CREATED" "a thread is registered before the kernel is asked for it"
step "*couldn't pass the thread arguments" "$WRITTEN $WRITTEN" "a thread whose arguments do not fit leaves nothing registered"
step "*stopped runtime*" "$WRITTEN $WRITTEN" "a thread of a stopped runtime leaves nothing registered"
step "" "$WRITTEN $DROPPED" "a thread.run killed as it waits for a runtime's lock leaves nothing registered"

lunatik stop "$SCRIPT" > /dev/null
check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

