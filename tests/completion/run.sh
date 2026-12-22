#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Runs completion regression tests and reports aggregated KTAP results.
#
# wait: completion:wait answers true for a completion signaled before it, with a
# timeout and with timeout 0, and false, alone, when the timeout elapses first;
# a timeout outside 0 to 2^31 - 1 raises "out of bounds". The first one asked
# is past msecs_to_jiffies's unsigned int, which a build without the bound
# truncates and waits on, so it fails there before -1 and 2^31, which that
# build reads as forever and would wait on until a signal.
#
# mailbox: mailbox:receive answers nil, alone, when its wait elapses, timeout 0
# included, and the message a send queued before it, and refuses a timeout
# outside 0 to 2^31 - 1, in the same order; mailbox:send answers false
# when the queue has no room for a message, which the receiver then never sees.
#
# stop: the stop of a spawned thread interrupts its completion:wait and its
# mailbox:receive, which raise ERESTARTSYS. Each is a spawn of its own, whose wait
# the module WAITMOD names. The body bounds its wait, so it ends on its own when no
# stop comes.
#
# Usage: sudo bash tests/completion/run.sh

DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"

TESTS="wait mailbox"
STOP="tests/completion/stop"
STOPS="completion mailbox"
WAITMOD="/lib/modules/lua/tests/completion/stop_wait.lua"
TOTAL=$(echo $TESTS $STOPS | wc -w)

cleanup() {
	for t in $TESTS; do
		lunatik stop "tests/completion/$t" 2>/dev/null
	done
	lunatik stop "$STOP" 2>/dev/null
	rm -f "$WAITMOD"
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan $TOTAL

for t in $TESTS; do
	if run_test "tests/completion/$t"; then
		ktap_pass "completion/$t"
	else
		ktap_fail "completion/$t"
	fi
done

for wait in $STOPS; do
	stopped_case "completion/stop: a stop interrupts the $wait wait, which raises ERESTARTSYS" \
		"$STOP" "$WAITMOD" "completion stop: " "$wait" ERESTARTSYS
	check_dmesg || { ktap_totals; exit 1; }
done

ktap_totals

