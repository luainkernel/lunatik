#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests the objects a runtime's creator hands its script body, the trailing arguments of
# lunatik.runtime and lunatik.percpu, which the body receives as its `...`.
#
# handoff_hidden is spawned, so the creator runs on a kernel thread and not under the driver's
# lock, which a chunk written to /dev/lunatik takes: a creator the driver ran would let the
# chunk in only after the body. It creates a softirq runtime of handoff_softirq, handing it a
# data object holding a key. The body compares the object's bytes with the key, prints that it
# holds, and waits, sleeping, which a softirq body may do before the runtime is armed, until a
# chunk written to the driver has looked; it then registers a marked LOCAL_IN netfilter hook,
# which a marked ping sees run once the runtime is armed. The chunk walks lunatik._ENV, the
# tables it holds included, for a data object with the key's bytes, and does not find it.
# handoff_published is the control: the same creator also publishes the key in lunatik._ENV
# while the body runs, and the same chunk finds it, so the miss is the hand-off's and not the
# search's.
#
# handoff_rows creates a process and a hardirq runtime and a softirq percpu set of handoff_recv,
# whose body reads the object it receives, a process runtime of handoff_order, with nil for its
# context and two objects, whose body reads the key as the second, and runtimes and a set of
# handoff_none created with no object, whose body sees `...` empty. A kernel built with
# CONFIG_PREEMPT_RT creates no hardirq runtime, and that row skips there. Both calls refuse a
# value that is not a Lunatik object, "invalid object", and a SINGLE object, "cannot share SINGLE
# object", each numbered by its position in the call, and a runtime handle, an object of a
# process-context class, handed to a softirq runtime. The script they are given is
# handoff_refused, whose body raises, so a refusal that came after the body ran would carry the
# body's message and not its own.
#
# Usage: sudo bash tests/runtime/handoff.sh

SOFTIRQ="tests/runtime/handoff_softirq"
HIDDEN="tests/runtime/handoff_hidden"
PUBLISHED="tests/runtime/handoff_published"
SCRIPT="tests/runtime/handoff_rows"
PROBE='return require("tests.runtime.handoff").probe()'
HOLDING="handoff: holding"
HOOKED="handoff: hook ran"
MARK=211

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup()
{
	lunatik stop "$SOFTIRQ" > /dev/null 2>&1
	lunatik stop "$HIDDEN" > /dev/null 2>&1
	lunatik stop "$PUBLISHED" > /dev/null 2>&1
	lunatik stop "$SCRIPT" > /dev/null 2>&1
}

trap cleanup EXIT
cleanup

hooked()
{
	ping -c 1 -W 1 -m $MARK 127.0.0.1 > /dev/null 2>&1
	dmesg_reaches "$HOOKED" $((hooks + 1))
}

# handoff <creator>: spawns the creator, writes the probe to the driver while the softirq body
# holds, and pings the hook the body registered; sets $held, $found and $ran
handoff()
{
	local holds hooks output
	holds=$(dmesg_since | grep -cF "$HOLDING")
	hooks=$(dmesg_since | grep -cF "$HOOKED")
	held=false found= ran=false
	output=$(lunatik spawn "$1" 2>&1)
	if [ -z "$output" ] && awaited dmesg_reaches "$HOLDING" $((holds + 1)); then
		held=true
		found=$(lunatik -e "$PROBE" 2>&1)
		awaited hooked && ran=true
	fi
	lunatik stop "$SOFTIRQ" > /dev/null 2>&1
	lunatik stop "$1" > /dev/null 2>&1
	[ -z "$output" ] || comment "$output"
}

# verdict <case> <detail>: passes the case when the detail is empty, and fails it with the detail
verdict()
{
	if [ -z "$2" ]; then
		ktap_pass "$1"
	else
		ktap_fail "$1"
		comment "$2"
	fi
}

row()
{
	if passed "handoff/$1"; then
		ktap_pass "$2"
	elif dmesg_since | grep -qE "SKIP[[:space:]]handoff/$1[[:space:]]"; then
		ktap_skip "$2"
	else
		ktap_fail "$2"
		comment "$(dmesg_since | grep -F "handoff/$1")"
	fi
}

ktap_header
ktap_plan 9

mark_dmesg
handoff "$HIDDEN"
detail=
$held && $ran || detail="held: $held, hook ran: $ran; $(dmesg_since | grep -E "$KTAP_ERRORS")"
verdict "a softirq body reads the object its creator hands it and registers a hook that runs" "$detail"
detail=
[ "$found" = false ] || detail="the chunk answered '$found'"
verdict "a chunk written to the driver while the body runs does not find the object" "$detail"

handoff "$PUBLISHED"
detail=
[ "$found" = true ] || detail="held: $held, the chunk answered '$found'"
verdict "the same chunk finds the object its creator also publishes in lunatik._ENV" "$detail"

run_script "$SCRIPT"
lunatik stop "$SCRIPT" > /dev/null 2>&1
row process "a process body receives the object"
row hardirq "a hardirq body receives the object"
row percpu "each body of a softirq percpu set receives the object"
row none "a body created with no object receives none"
row refused "both calls refuse an invalid object, a SINGLE object and a process-context class into a softirq runtime"

check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

