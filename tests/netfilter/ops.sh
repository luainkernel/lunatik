#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# netfilter.register keeps the hook's function and its skb in a table of its own:
# the function is the one the options held at the registration, and the skb goes
# with it when the hook is stopped or the registration raises.
#
# - ops.lua registers a LOCAL_OUT hook, stops it, registers it again, assigns a
#   function that drops to the hook field of the options and collects. A ping with
#   the hook's mark must go through and reach the function registered, and a
#   kprobe on luaskb_release reads that the stop of the script frees one skb, that
#   of the hook left running. It runs on a plain runtime and on a percpu set, where
#   the runtime of CPU 0 alone registers.
# - ops_raised.lua, in one runtime of a percpu set, recurses through pcall to the
#   bound on nested C calls and registers a hook from the deepest level upwards
#   until a level has room for the call, from $HOOKS starting depths, so that some
#   netfilter.register crosses the bound and raises after it has made its skb. The
#   script then collects: a skb freed before its stop shows that a call did raise
#   there, and the stop must free one skb for each hook registered.
#
# Usage: sudo bash tests/netfilter/ops.sh

SCRIPT="tests/netfilter/ops"
RAISED="tests/netfilter/ops_raised"
MODULE="luanetfilter"
REPORT="netfilter ops: registered"
MARK=234
HOOKS=8 # HOOKS in ops_raised.lua
FREED="lunatik_ops/luaskb_release"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup()
{
	lunatik stop "$SCRIPT" > /dev/null 2>&1
	lunatik stop "$RAISED" > /dev/null 2>&1
	kprobe_remove "$FREED"
}
trap cleanup EXIT
cleanup

probe()
{
	kprobe_place "$FREED" 'luaskb_release' || skip_script "netfilter/ops: couldn't probe luaskb_release"
}

# stops <script>: stops it, with $freed the skbs freed before its stop and $left those its stop frees
stops()
{
	freed=$(kprobe_hits "$FREED")
	lunatik stop "$1" > /dev/null 2>&1
	left=$(($(kprobe_hits "$FREED") - freed))
	kprobe_remove "$FREED"
}

# keeps <label> [<runtime option>]
keeps()
{
	local status name

	mark_dmesg
	probe
	run_script --context=softirq $2 "$SCRIPT"
	taskset -c 0 ping -c 1 -W 1 -m $MARK 127.0.0.1 > /dev/null 2>&1
	status=$?
	stops "$SCRIPT"
	name="$1: a function assigned to the options after register does not replace the callback"
	[ $status -eq 0 ] && dmesg_since | grep -qF "$REPORT" || fail "$name: the ping did not reach the one registered"
	ktap_pass "$name"
	name="$1: a stopped hook leaves no skb"
	[ "$left" -eq 1 ] || fail "$name: the stop freed $left skbs, for one hook left running"
	ktap_pass "$name"
	check_dmesg && ktap_pass "$1: no Lua errors, kernel warnings or oopses"
}

[ -e /sys/module/$MODULE ] || skip_script "netfilter/ops: $MODULE not loaded"
command -v taskset > /dev/null 2>&1 || skip_script "netfilter/ops: taskset not available"

ktap_header
ktap_plan 8

keeps "plain"
keeps "percpu" --percpu

mark_dmesg
probe
run_script --context=softirq --percpu "$RAISED"
stops "$RAISED"
name="percpu: a register that raises leaves no skb"
[ "$left" -eq "$HOOKS" ] || fail "$name: the stop freed $left skbs, for $HOOKS hooks registered"
[ "$freed" -gt 0 ] || fail "$name: no registration raised once it had made its skb"
ktap_pass "$name"
check_dmesg && ktap_pass "raising: no Lua errors, kernel warnings or oopses"

ktap_totals

