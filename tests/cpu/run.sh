#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Runs cpu regression tests and reports aggregated KTAP results.
#
# stats: cpu.stats() takes a CPU id from Lua. It answers every online CPU with
# its counters, and refuses an id outside [0, cpu.maxid()] as out of bounds:
# -1, the first id past the possible ones, 2^32 (whose low 32 bits are CPU 0),
# and the integer extremes. The refusal comes before the online test, whose bit
# lookup reads past the mask for an id the cast leaves at or past NR_CPUS, as it
# does -1 and math.maxinteger. A build without the bound does not fail the -1
# case, it reads past the online mask, so the suite skips unless the luacpu it
# runs against carries the refusal: the bound is inline, so no symbol of its own
# is in /proc/kallsyms, and the message is what the installed luacpu.ko has.
#
# offline: cpu.stats() answers nil for a possible CPU that is not online, which
# hotplug can take away between cpu.online() and the call, where a raise would
# end the loop of a sampler such as examples/cpuexporter. It skips on a host
# whose possible CPUs are all online, since taking one away there would disturb
# whatever else runs on it.
#
# ids: cpu.possible(), cpu.present() and cpu.online() each yield their CPUs in
# ascending order, as many as cpu.num_possible(), cpu.num_present() and
# cpu.num_online() count, and the step they return refuses an id outside
# [-1, cpu.maxid()] as out of bounds: -2, cpu.maxid() + 1, 2^32 and the integer
# extremes. A step that yields one id twice fails at the second yield rather
# than looping. cpu.maxid() is the last possible CPU.
#
# irq: the checks of ids, and that cpu.stats() answers every online CPU, pass in
# a softirq and in a hardirq runtime past its body, the state a hook calls from.
# A resume from a process script reaches it: it runs irq_recv.lua's function
# under the runtime's lock, with bottom halves off in the one and IRQs off in the
# other, where the refusal's error and the table of cpu.stats() are allocated too.
#
# Usage: sudo bash tests/cpu/run.sh

DIR="$(dirname "$(readlink -f "$0")")"

MODULE="luacpu"
REFUSAL="out of bounds"

source "$DIR/../lib.sh"

TESTS="stats ids offline irq"
POSSIBLE=/sys/devices/system/cpu/possible
ONLINE=/sys/devices/system/cpu/online
TOTAL=$(echo $TESTS | wc -w)

cleanup() {
	for t in $TESTS; do
		lunatik stop "tests/cpu/$t" 2>/dev/null
	done
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan $TOTAL

carries $MODULE "$REFUSAL" || {
	for t in $TESTS; do
		ktap_skip "cpu/$t: the $MODULE it runs against does not carry the bound: an unbounded id would read past the online mask"
	done
	ktap_totals
	exit 0
}

for t in $TESTS; do
	if [ "$t" = offline ] && [ "$(cat $POSSIBLE)" = "$(cat $ONLINE)" ]; then
		ktap_skip "cpu/$t: every possible CPU is online"
	elif run_test "tests/cpu/$t"; then
		ktap_pass "cpu/$t"
	else
		ktap_fail "cpu/$t"
	fi
done

ktap_totals

