#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests that the stop of a spawned thread ends its wait in a socket's receive,
# accept, send and connect, which raises EINTR under a receive or a send timeout.
# Each is a spawn of its own, whose wait the module WAITMOD names, over AF_UNIX
# streams in the abstract namespace: a receive with nothing to read, an accept with
# no connection pending, a send into a buffer earlier ones filled, and a connect
# to a listener whose backlog another one filled. The send runs once more over TCP,
# on the loopback, whose wait for room is another of the kernel's. The timeout is
# past the stop, so the body ends on its own when no stop comes, and the call then
# answers instead of raising.
#
# Usage: sudo bash tests/socket/stop.sh

SCRIPT="tests/socket/stop"
MODULE="luasocket"
WAITS=(receive accept send "send over TCP" connect)
WAITMOD="/lib/modules/lua/tests/socket/stop_wait.lua"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" 2>/dev/null
	rm -f "$WAITMOD"
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan ${#WAITS[@]}

cat /sys/module/$MODULE/refcnt > /dev/null 2>&1 || skip_script "$MODULE not loaded"
[ -e /proc/net/unix ] || skip_script "no AF_UNIX support"

for wait in "${WAITS[@]}"; do
	stopped_case "socket stop: a stop ends the wait of a $wait, which raises EINTR under a timeout" \
		"$SCRIPT" "$WAITMOD" "socket stop: " "$wait" EINTR
	check_dmesg || { ktap_totals; exit 1; }
done

ktap_totals

