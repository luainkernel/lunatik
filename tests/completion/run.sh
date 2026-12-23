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
# build reads as forever and would wait on until a signal. In a softirq and in a
# hardirq runtime it raises the runtime context mismatch. The refused call is made
# from a script body with timeout 0, where a build without the refusal answers false
# and fails the case, and never from a callback, where it would sleep in atomic
# context. The same refusal as such a runtime stops is tests/runtime/closing.sh's.
# mailbox:receive raises it in that script body too, with a message queued, which stays
# in the queue: a receive that reads the queue before it waits answers the message or
# loses it.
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
# signal: a SIGTERM to the CLI interrupts the completion:wait of the script it runs,
# which raises ERESTARTSYS. The script bounds its wait too.
#
# Usage: sudo bash tests/completion/run.sh

DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"

TESTS="wait mailbox"
STOP="tests/completion/stop"
STOPS="completion mailbox"
WAITMOD="/lib/modules/lua/tests/completion/stop_wait.lua"
SIGNAL="tests/completion/signal"
TOTAL=$(($(echo $TESTS $STOPS | wc -w) + 1))

cleanup() {
	for t in $TESTS; do
		lunatik stop "tests/completion/$t" 2>/dev/null
	done
	lunatik stop "$STOP" 2>/dev/null
	lunatik stop "$SIGNAL" 2>/dev/null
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

name="completion/signal: a signal to the CLI interrupts the wait, which raises ERESTARTSYS"
mark_dmesg
lunatik run "$SIGNAL" > /dev/null 2>&1 &
runner=$!
awaited dmesg_reaches "completion signal: waits" 1 && sleep 1 && kill -TERM $runner
wait $runner 2>/dev/null
if dmesg_since | grep -q "completion signal: ERESTARTSYS"; then
	ktap_pass "$name"
else
	comment "$(dmesg_since | grep "completion signal:")"
	ktap_fail "$name"
fi
check_dmesg || { ktap_totals; exit 1; }

ktap_totals

