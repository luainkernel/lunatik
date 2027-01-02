#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# A probe.new that raises leaves no kprobe, and no handlers table, of its own,
# and releases its handle at once.
#
# No case makes an allocation fail: nest.lua recurses through pcall and, on the
# way out, calls probe.new at the first level where it starts. It does so from
# eight starting depths, each with a target of its own, so that at some depth
# probe.new crosses the limit on nested C calls and raises "C stack overflow"
# as it stores its handle.
#
# - nested.lua makes those calls as a plain runtime, its collector stopped so that
#   no probe object is collected: the kernel then holds one kprobe for each target
#   whose probe.new succeeded, and none for a call that raised, and a kprobe on
#   luaprobe_release counts one probe object released for each such call before
#   the script returns. Skips that count where that kprobe cannot be placed;
# - the same script runs as a percpu script, whose runtimes all make those calls:
#   the kernel holds one kprobe for each target whose probe.new succeeded in some
#   runtime;
# - nested_shared.lua is a percpu script whose runtimes but the last register every
#   target first, and whose last one then makes those calls and collects: the
#   kprobes the others registered stay. Skips with one possible CPU;
# - refused.lua, as a plain runtime and as a percpu script, calls probe.new twice
#   on a symbol the kernel does not have, the second time with a post handler, and
#   collects: both calls raise ENOENT and the handlers tables are collected. In the
#   percpu script, a refused probe left in the set would make the second call raise
#   an error other than ENOENT;
# - closed.lua, its collector stopped, makes one such call: a kprobe on
#   luaprobe_release counts the probe object released before the script returns.
#   One not released would keep the runtime open if the runtime were dropped
#   without a stop. Skips where that kprobe cannot be placed.
#
# The first three, and the release count of the first, skip where debugfs does not
# list the kprobes.
#
# Usage: sudo bash tests/probe/nested.sh

SCRIPT="tests/probe/nested"
SHARED="tests/probe/nested_shared"
REFUSED="tests/probe/refused"
CLOSED="tests/probe/closed"
RELEASE="nested/probe_release"
TARGETS=8 # must match the targets of nest.lua
PLAINCASE="a probe.new that raises in a plain runtime leaves no kprobe"
PERCPUCASE="a probe.new that raises in a percpu script leaves no kprobe"
SHAREDCASE="a probe.new that raises in one runtime leaves the kprobe the others registered"
REFUSEDCASE="a probe.new the kernel refuses keeps none of its handlers"
CLOSEDCASE="a probe.new the kernel refuses releases its handle at once"
RAISEDCASE="a probe.new that raises while it stores its handle releases it at once"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"
source "$(dirname "$(readlink -f "$0")")/common.sh"

cleanup()
{
	lunatik stop "$SCRIPT" > /dev/null 2>&1
	lunatik stop "$SHARED" > /dev/null 2>&1
	lunatik stop "$REFUSED" > /dev/null 2>&1
	lunatik stop "$CLOSED" > /dev/null 2>&1
	kprobe_remove "$RELEASE"
}

# bounded <script> <run options...>: runs a script that calls probe.new near the limit on nested C calls, and
# stops it. Sets idle, armed and stopped to the number of kprobes the kernel held before, while and after it
# ran; kept to the number of targets whose probe.new succeeded in some runtime; raised to the number of
# calls that raised "C stack overflow" after probe.new had started; and released to what the kprobe on
# luaprobe_release, where one is placed, counted before the stop
bounded()
{
	local script=$1
	shift
	mark_dmesg
	idle=$(kprobes)
	run_script "$@" "$script"
	armed=$(kprobes)
	released=$(kprobe_hits "$RELEASE")
	lunatik stop "$script" > /dev/null 2>&1
	stopped=$(kprobes)
	kept=$(dmesg_since | grep -o "probe nested: [a-z]* kept" | sort -u | grep -c "")
	raised=$(dmesg_since | grep -c "probe nested: [a-z]* C stack overflow")
	check_dmesg || { ktap_totals; exit 1; }
}

# passes <case> when some call raised, the kernel held <count> kprobes of the script while it ran and none
# once it stopped; a failed case does not end the test, so that each runtime layout reports on its own
holds()
{
	local name=$1 count=$2
	if [ "$raised" -gt 0 ] && [ "$armed" = "$((idle + count))" ] && [ "$stopped" = "$idle" ]; then
		ktap_pass "$name"
	else
		echo "# $raised calls raised, $((armed - idle)) kprobes armed, expected $count, $((stopped - idle)) left"
		ktap_fail "$name"
	fi
}

trap cleanup EXIT
cleanup

ktap_header
ktap_plan 6

if [ -z "$(kprobes)" ]; then
	ktap_skip "$PLAINCASE: no $KPROBES"
	ktap_skip "$PERCPUCASE: no $KPROBES"
	ktap_skip "$SHAREDCASE: no $KPROBES"
	ktap_skip "$RAISEDCASE: no $KPROBES"
else
	if kprobe_place "$RELEASE" luaprobe_release; then counted=1; else counted=; fi
	bounded "$SCRIPT" --context=hardirq
	kprobe_remove "$RELEASE"
	holds "$PLAINCASE" "$kept"
	if [ -z "$counted" ]; then
		ktap_skip "$RAISEDCASE: no kprobe on luaprobe_release"
	elif [ "$raised" -gt 0 ] && [ "$released" = "$raised" ]; then
		ktap_pass "$RAISEDCASE"
	else
		echo "# $raised calls raised, $released handles released before the script was stopped"
		ktap_fail "$RAISEDCASE"
	fi

	bounded "$SCRIPT" --context=hardirq --percpu
	holds "$PERCPUCASE" "$kept"

	if [ "$(cat /sys/devices/system/cpu/possible)" = 0 ]; then
		ktap_skip "$SHAREDCASE: one possible CPU"
	else
		bounded "$SHARED" --context=hardirq --percpu
		holds "$SHAREDCASE" "$TARGETS"
	fi
fi

mark_dmesg
run_script --context=hardirq "$REFUSED"
lunatik stop "$REFUSED" > /dev/null 2>&1
run_script --context=hardirq --percpu "$REFUSED"
lunatik stop "$REFUSED" > /dev/null 2>&1
check_dmesg || { ktap_totals; exit 1; }
lines=$(dmesg_since | grep -F "probe refused: ")
if [ -n "$lines" ] && ! grep -qvF "probe refused: ENOENT ENOENT dropped" <<< "$lines"; then
	ktap_pass "$REFUSEDCASE"
else
	comment "$lines"
	ktap_fail "$REFUSEDCASE"
fi

if ! kprobe_place "$RELEASE" luaprobe_release; then
	ktap_skip "$CLOSEDCASE: no kprobe on luaprobe_release"
else
	mark_dmesg
	run_script --context=hardirq "$CLOSED"
	released=$(kprobe_hits "$RELEASE")
	lunatik stop "$CLOSED" > /dev/null 2>&1
	kprobe_remove "$RELEASE"
	check_dmesg || { ktap_totals; exit 1; }
	if [ "$released" = 1 ]; then
		ktap_pass "$CLOSEDCASE"
	else
		echo "# $released handles released before the script returned, expected 1"
		ktap_fail "$CLOSEDCASE"
	fi
fi

ktap_totals

