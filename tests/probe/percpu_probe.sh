#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Regression test for a kprobe in a percpu script: the runtimes share one
# kprobe on the personality syscall, so a pinned call, which common.sh's own_call
# makes between two of another task that the handlers do not count, is handled
# exactly once and by the runtime of the CPU it ran on, which for a kprobe is
# where the syscall executed, with no runtime reached through a kprobe it did not
# register; the set arms that one kprobe however many runtimes it has, and
# unregisters it when it stops; a call reaching the shared kprobe while
# the runtimes are still being created, pinned to the CPU whose runtime is
# published last, is dropped, and the same call is counted once they are up; the
# same script run as a plain runtime drops a call that reaches its kprobe before
# the script body returned, the path where readiness is the only thing between
# arming and the handler, since a plain runtime is published from the start; one
# set holds a kprobe per target, and a second probe on the same symbol in one
# runtime is refused, leaving no kprobe armed; stop, enable and disable are
# refused in a percpu runtime, where the object owns the kprobe; a probe from a
# handler, after the script loaded, is refused before it could sleep in hardirq;
# the same script probes as a plain hardirq runtime, arming its own kprobe and
# unregistering it when it stops; a plain runtime stops its own probe, twice with
# no effect, is refused an enable and a disable afterwards, and refuses a probe on
# a symbol the kernel does not have with ENOENT; and a set whose last runtime
# errors releases the kprobe the earlier ones shared, leaving no kprobe armed, no
# script registered and no use-count on the probe module.
#
# The early script's body waits, after arming its kprobe, for a dummy netdev the
# test creates once its calls have returned, so each of them arrives before the
# body returns. Its two cases skip where no dummy device can be created, and where
# the body stopped waiting before the test created the netdev.
#
# Usage: sudo bash tests/probe/percpu_probe.sh

SCRIPT="tests/probe/percpu_probe"
TWICE="tests/probe/percpu_probe_twice"
STOP="tests/probe/percpu_probe_stop"
PLAIN="tests/probe/percpu_probe_plain"
EARLY="tests/probe/percpu_probe_early"
LATE="tests/probe/percpu_probe_late"
ROLLBACK="tests/probe/percpu_probe_rollback"
ARMED="percpu probe early: armed"
GAVEUP="percpu probe early: gave up"
RELEASE="lunatik_release" # must match RELEASE in percpu_probe_early.lua
TARGETS="percpu probe twice: two targets armed"
EARLYPERCPU="a call reaching the shared kprobe before the runtimes are published is dropped"
EARLYPLAIN="a call reaching a plain runtime's kprobe before the script body returns is dropped"
KPROBES="/sys/kernel/debug/kprobes/list"
REFCNT="/sys/module/luaprobe/refcnt"
COUNT=3
TRIES=100

source "$(dirname "$(readlink -f "$0")")/../lib.sh"
source "$(dirname "$(readlink -f "$0")")/common.sh"

cleanup()
{
	wait # a failed run leaves trigger_when_armed running, which creates the netdev
	lunatik stop "$SCRIPT" > /dev/null 2>&1
	lunatik stop "$TWICE" > /dev/null 2>&1
	lunatik stop "$STOP" > /dev/null 2>&1
	lunatik stop "$PLAIN" > /dev/null 2>&1
	lunatik stop "$EARLY" > /dev/null 2>&1
	lunatik stop "$LATE" > /dev/null 2>&1
	lunatik stop "$ROLLBACK" > /dev/null 2>&1
	ip link del "$RELEASE" 2> /dev/null
}

# how many kprobes the kernel holds; nothing where debugfs does not say
kprobes()
{
	[ -r "$KPROBES" ] && grep -c "" "$KPROBES"
}

# COUNT calls of the test's own to the probed syscall
trigger()
{
	local i
	for ((i = 0; i < COUNT; i++)); do
		own_call "$1"
	done
}

# waits for the early script to report its kprobe armed, makes the calls, and once they returned
# creates the netdev its body waits for
trigger_when_armed()
{
	awaited dmesg_reaches "$ARMED" 1 || return
	trigger "$1"
	ip link add "$RELEASE" type dummy
}

# runs the early script with calls made while its body waits: run_early <case> <cpu or empty> <run options...>;
# where no dummy device can be created, or the body gave up before it was released, skips the case and returns 1
run_early()
{
	local name=$1 pin=$2 calls
	shift 2
	if ! { ip link add "$RELEASE" type dummy && ip link del "$RELEASE"; } 2> /dev/null; then
		ktap_skip "$name: cannot create a dummy device"
		return 1
	fi
	mark_dmesg
	trigger_when_armed "$pin" &
	calls=$!
	run_script "$@" "$EARLY"
	wait $calls
	ip link del "$RELEASE" 2> /dev/null
	check_dmesg || { ktap_totals; exit 1; }
	dmesg_since | grep -qF "$GAVEUP" || return 0
	lunatik stop "$EARLY" > /dev/null 2>&1
	ktap_skip "$name: the body gave up before it was released"
	return 1
}

trap cleanup EXIT
cleanup

ktap_header
ktap_plan 9

command -v taskset > /dev/null 2>&1 && command -v setarch > /dev/null 2>&1 || {
	echo "# SKIP: taskset or setarch not available"
	ktap_skip "the runtimes share one kprobe: each call is handled once, by the runtime of the CPU it ran on"
	ktap_skip "$EARLYPERCPU"
	ktap_skip "$EARLYPLAIN"
	ktap_skip "one set holds a kprobe per target; a second probe on the same symbol is refused, leaving none armed"
	ktap_skip "stop, enable and disable are refused in a percpu runtime"
	ktap_skip "a probe from a handler, after load, is refused"
	ktap_skip "the same script probes as a plain hardirq runtime, arming and unregistering its own kprobe"
	ktap_skip "a plain runtime stops its probe once, refuses enable and disable afterwards and an unknown symbol"
	ktap_skip "a set whose last runtime errors releases the kprobe the earlier ones shared"
	ktap_totals
	exit 0
}

cpu=$(sed 's/.*[-,]//' /sys/devices/system/cpu/online)

mark_dmesg
idle=$(kprobes)
run_script --context=hardirq --percpu "$SCRIPT"
armed=$(kprobes)
trigger "$cpu"
check_dmesg || { ktap_totals; exit 1; }
dmesg_since | grep -qF "couldn't find probe table" && fail "a kprobe fired on a runtime that did not register it"
hits=$(dmesg_since | grep -c "percpu probe: cpu $cpu$")
others=$(dmesg_since | grep -o "percpu probe: cpu [0-9]*" | grep -vc "cpu $cpu$")
lunatik stop "$SCRIPT" > /dev/null 2>&1
stopped=$(kprobes)
[ "$hits" = "$COUNT" ] || fail "the runtime of CPU $cpu counted $hits of $COUNT"
[ "$others" = "0" ] || fail "$others hits landed on another runtime: $(dmesg_since | grep -o 'percpu probe: cpu [0-9]*' | sort -u | tr '\n' ' ')"
if [ -n "$armed" ]; then
	[ "$armed" = "$((idle + 1))" ] || fail "the runtimes armed $((armed - idle)) kprobes on one target"
	[ "$stopped" = "$idle" ] || fail "stopping the set left $((stopped - idle)) kprobes armed"
fi
ktap_pass "the runtimes share one kprobe: each call is handled once, by the runtime of the CPU it ran on"

if run_early "$EARLYPERCPU" "$cpu" --context=hardirq --percpu; then
	dmesg_since | grep -qF "couldn't find probe table" && fail "a kprobe fired for a runtime that did not register it"
	early_hits=$(dmesg_since | grep -c "percpu probe early: cpu")
	trigger "$cpu"
	late_hits=$(dmesg_since | grep -c "percpu probe early: cpu $cpu\$")
	lunatik stop "$EARLY" > /dev/null 2>&1
	[ "$early_hits" = "0" ] || fail "$early_hits calls were handled before the runtimes were published"
	[ "$late_hits" = "$COUNT" ] || fail "the same trigger counted $late_hits of $COUNT once the runtimes were published"
	ktap_pass "$EARLYPERCPU"
fi

idle=$(kprobes)
if run_early "$EARLYPLAIN" "" --context=hardirq; then
	armed=$(kprobes)
	dmesg_since | grep -qF "couldn't find probe table" && fail "a kprobe fired before the runtime held its probe table"
	early_hits=$(dmesg_since | grep -c "percpu probe early: cpu plain$")
	trigger
	late_hits=$(dmesg_since | grep -c "percpu probe early: cpu plain$")
	lunatik stop "$EARLY" > /dev/null 2>&1
	stopped=$(kprobes)
	[ "$early_hits" = "0" ] || fail "$early_hits calls were handled before the plain runtime was ready"
	[ "$late_hits" = "$COUNT" ] || fail "the same trigger counted $late_hits of $COUNT once the plain runtime was ready"
	if [ -n "$armed" ]; then
		[ "$armed" = "$((idle + 1))" ] || fail "the plain runtime armed $((armed - idle)) kprobes"
		[ "$stopped" = "$idle" ] || fail "stopping the plain runtime left $((stopped - idle)) kprobes armed"
	fi
	ktap_pass "$EARLYPLAIN"
fi

mark_dmesg
idle=$(kprobes)
output=$(lunatik run --context=hardirq --percpu "$TWICE" 2>&1)
echo "$output" | grep -q "probe already registered" || fail "the second registration was not refused: $output"
check_dmesg || { ktap_totals; exit 1; }
rolled=$(kprobes)
dmesg_since | grep -qF "$TARGETS" || fail "the probe on a second target was taken for the one already in the set"
listed=$(lunatik list)
case "$listed" in
	*"$TWICE"*) fail "the refused run left the script registered: $listed" ;;
esac
if [ -n "$idle" ]; then
	[ "$rolled" = "$idle" ] || fail "the refused run left $((rolled - idle)) kprobes armed"
fi
ktap_pass "one set holds a kprobe per target; a second probe on the same symbol is refused, leaving none armed"

mark_dmesg
run_script --context=hardirq --percpu "$STOP"
check_dmesg || { ktap_totals; exit 1; }
lunatik stop "$STOP" > /dev/null 2>&1
ktap_pass "stop, enable and disable are refused in a percpu runtime"

mark_dmesg
run_script --context=hardirq --percpu "$LATE"
trigger "$cpu"
check_dmesg || { ktap_totals; exit 1; }
lunatik stop "$LATE" > /dev/null 2>&1
refused=$(dmesg_since | grep -c "percpu probe late: not allowed once the runtime is armed")
[ "$refused" = "$COUNT" ] || \
	fail "the late probe was refused $refused times on $COUNT calls: $(dmesg_since | grep 'percpu probe late')"
ktap_pass "a probe from a handler, after load, is refused"

mark_dmesg
idle=$(kprobes)
run_script --context=hardirq "$SCRIPT"
armed=$(kprobes)
trigger "$cpu"
check_dmesg || { ktap_totals; exit 1; }
plain=$(dmesg_since | grep -c "percpu probe: cpu plain$")
lunatik stop "$SCRIPT" > /dev/null 2>&1
stopped=$(kprobes)
[ "$plain" = "$COUNT" ] || fail "the plain runtime counted $plain of $COUNT"
if [ -n "$armed" ]; then
	[ "$armed" = "$((idle + 1))" ] || fail "the plain runtime armed $((armed - idle)) kprobes"
	[ "$stopped" = "$idle" ] || fail "stopping the plain runtime left $((stopped - idle)) kprobes armed"
fi
ktap_pass "the same script probes as a plain hardirq runtime, arming and unregistering its own kprobe"

mark_dmesg
run_script --context=hardirq "$PLAIN"
check_dmesg || { ktap_totals; exit 1; }
lunatik stop "$PLAIN" > /dev/null 2>&1
ktap_pass "a plain runtime stops its probe once, refuses enable and disable afterwards and an unknown symbol"

mark_dmesg
idle=$(kprobes)
held=$(cat "$REFCNT" 2>/dev/null)
output=$(lunatik run --context=hardirq --percpu "$ROLLBACK" 2>&1)
echo "$output" | grep -q "refusing the last runtime" || fail "the set did not reach the intentional error: $output"
check_dmesg || { ktap_totals; exit 1; }
rolled=$(kprobes)
released=$(cat "$REFCNT" 2>/dev/null)
listed=$(lunatik list)
case "$listed" in
	*"$ROLLBACK"*) fail "the refused set left the script registered: $listed" ;;
esac
if [ -n "$idle" ]; then
	[ "$rolled" = "$idle" ] || fail "the rollback left $((rolled - idle)) kprobes armed"
fi
if [ -n "$held" ]; then
	[ "$released" = "$held" ] || fail "the rollback leaked luaprobe use-counts: $held -> $released"
fi
ktap_pass "a set whose last runtime errors releases the kprobe the earlier ones shared"

ktap_totals

