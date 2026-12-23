#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Covers which handler a hit runs, over the four handlers tables probe.new takes:
# only pre, only post, both, and neither. Each script probes the personality
# syscall, and common.sh's own_call calls it once, between two calls of another
# task, on which a handler prints nothing, as on any other process's. So the count
# is exact: the handler the table defines runs once, and the one it does not never
# runs. The empty table has nothing to print, so what it asserts is that probe.new
# still succeeds and arms one kprobe; each of those rows checks that kprobe, armed
# on load and gone on stop.
#
# probe.new reads the table once, when it registers, to decide whether the kernel
# installs a post handler, and reads it again on every hit to find the handler. So a
# fifth row registers an empty table and adds both handlers to it afterwards: the pre
# fires, since only the lookup on the hit decides it, and the post does not, since the
# kernel was never given a post handler to call. A sixth runs a percpu script whose
# runtimes disagree about one and asserts that the set is refused, leaving no kprobe
# armed, rather than letting the first registration decide for the others. The sixth
# needs a second runtime, so it skips where one CPU is possible.
#
# Whether a hit runs a handler at all is the probe's state: a seventh row disables
# its probe on load, which stays registered and runs nothing on the hit, and an
# eighth disables and enables it again, which runs the pre handler once. A ninth
# asks probe.new for a pre and a post that are a number, a string and a table,
# each refused with "bad field" naming it, where a build that ignores them arms a
# kprobe that runs nothing.
#
# Only pre was covered before: nothing in the tree registered a post handler, so
# the post half of every hit was untested. What these rows hold is the behaviour
# around the handler lookup, not its cost. A build that ran the handler the table
# does not have, or stopped running the one it does, is what they catch.
#
# Usage: sudo bash tests/probe/handlers.sh

PRE="tests/probe/handlers_pre"
POST="tests/probe/handlers_post"
BOTH="tests/probe/handlers_both"
NONE="tests/probe/handlers_none"
LATE="tests/probe/handlers_late"
SET="tests/probe/handlers_set"
DISABLED="tests/probe/handlers_disabled"
ENABLED="tests/probe/handlers_enabled"
REFUSED="tests/probe/handlers_refused"
KPROBES="/sys/kernel/debug/kprobes/list"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"
source "$(dirname "$(readlink -f "$0")")/common.sh"

cleanup()
{
	lunatik stop "$PRE" > /dev/null 2>&1
	lunatik stop "$POST" > /dev/null 2>&1
	lunatik stop "$BOTH" > /dev/null 2>&1
	lunatik stop "$NONE" > /dev/null 2>&1
	lunatik stop "$LATE" > /dev/null 2>&1
	lunatik stop "$SET" > /dev/null 2>&1
	lunatik stop "$DISABLED" > /dev/null 2>&1
	lunatik stop "$ENABLED" > /dev/null 2>&1
	lunatik stop "$REFUSED" > /dev/null 2>&1
}

# how many kprobes the kernel holds; nothing where debugfs does not say
kprobes()
{
	[ -r "$KPROBES" ] && grep -c "" "$KPROBES"
}

# runs one script over a single call to the probed syscall, and reports what each
# handler printed and what the kprobe list held on the way
row()
{
	mark_dmesg
	idle=$(kprobes)
	run_script --context=hardirq "$1"
	armed=$(kprobes)
	own_call
	sleep 1
	lunatik stop "$1" > /dev/null 2>&1
	stopped=$(kprobes)
	check_dmesg || { ktap_totals; exit 1; }
	pre_hits=$(dmesg_since | grep -cF "probe handlers: pre")
	post_hits=$(dmesg_since | grep -cF "probe handlers: post")
}

armed_one()
{
	[ -n "$idle" ] || return 0
	[ "$armed" = "$((idle + 1))" ] || fail "$1 armed $((armed - idle)) kprobes"
	[ "$stopped" = "$idle" ] || fail "$1 left $((stopped - idle)) kprobes armed"
}

trap cleanup EXIT
cleanup

ktap_header
ktap_plan 9

command -v setarch > /dev/null 2>&1 || {
	echo "# SKIP: setarch not available"
	ktap_skip "a table with only a pre handler runs it, and runs nothing on the post hit"
	ktap_skip "a table with only a post handler runs it, and runs nothing on the pre hit"
	ktap_skip "a table with both handlers runs each of them once"
	ktap_skip "an empty handlers table arms a kprobe that runs nothing"
	ktap_skip "handlers added to the table after probe.new: the pre fires, the post does not"
	ktap_skip "a set whose runtimes disagree on the post handler is refused, leaving none armed"
	ktap_skip "a probe disabled on load stays registered and runs nothing"
	ktap_skip "a probe disabled and enabled again on load runs its pre handler"
	ktap_skip "probe.new refuses a pre or a post that is not a function"
	ktap_totals
	exit 0
}

row "$PRE"
[ "$pre_hits" = "1" ] || fail "the pre handler ran $pre_hits times on one call"
[ "$post_hits" = "0" ] || fail "a table with no post handler ran one $post_hits times"
armed_one "the pre handler"
ktap_pass "a table with only a pre handler runs it, and runs nothing on the post hit"

row "$POST"
[ "$post_hits" = "1" ] || fail "the post handler ran $post_hits times on one call"
[ "$pre_hits" = "0" ] || fail "a table with no pre handler ran one $pre_hits times"
armed_one "the post handler"
ktap_pass "a table with only a post handler runs it, and runs nothing on the pre hit"

row "$BOTH"
[ "$pre_hits" = "1" ] || fail "the pre handler ran $pre_hits times on one call"
[ "$post_hits" = "1" ] || fail "the post handler ran $post_hits times on one call"
armed_one "both handlers"
ktap_pass "a table with both handlers runs each of them once"

row "$NONE"
[ "$pre_hits" = "0" ] || fail "an empty handlers table ran a pre handler $pre_hits times"
[ "$post_hits" = "0" ] || fail "an empty handlers table ran a post handler $post_hits times"
armed_one "the empty table"
ktap_pass "an empty handlers table arms a kprobe that runs nothing"

row "$LATE"
[ "$pre_hits" = "1" ] || fail "a pre handler added after probe.new ran $pre_hits times on one call"
[ "$post_hits" = "0" ] || fail "a post handler added after probe.new ran $post_hits times"
armed_one "the late handlers"
ktap_pass "handlers added to the table after probe.new: the pre fires, the post does not"

if [ "$(sed 's/.*[-,]//' /sys/devices/system/cpu/possible)" = "0" ]; then
	echo "# SKIP: one possible CPU, so a set has one runtime and nothing to disagree about"
	ktap_skip "a set whose runtimes disagree on the post handler is refused, leaving none armed"
else
	mark_dmesg
	idle=$(kprobes)
	output=$(lunatik run --context=hardirq --percpu "$SET" 2>&1)
	echo "$output" | grep -q "probe registered with a different post handler" || \
		fail "the set was not refused: $output"
	check_dmesg || { ktap_totals; exit 1; }
	rolled=$(kprobes)
	listed=$(lunatik list)
	case "$listed" in
		*"$SET"*) fail "the refused run left the script registered: $listed" ;;
	esac
	if [ -n "$idle" ]; then
		[ "$rolled" = "$idle" ] || fail "the refused run left $((rolled - idle)) kprobes armed"
	fi
	ktap_pass "a set whose runtimes disagree on the post handler is refused, leaving none armed"
fi

row "$DISABLED"
[ "$pre_hits" = "0" ] || fail "a disabled probe ran its pre handler $pre_hits times"
armed_one "the disabled probe"
ktap_pass "a probe disabled on load stays registered and runs nothing"

row "$ENABLED"
[ "$pre_hits" = "1" ] || fail "a probe disabled and enabled again ran its pre handler $pre_hits times on one call"
armed_one "the enabled probe"
ktap_pass "a probe disabled and enabled again on load runs its pre handler"

run_test --context=hardirq "$REFUSED" || fail "probe.new took a handler that is not a function"
lunatik stop "$REFUSED" > /dev/null 2>&1
ktap_pass "probe.new refuses a pre or a post that is not a function"

ktap_totals

