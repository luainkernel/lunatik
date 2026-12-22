#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests that socket:send() answers false when a send timeout (SO_SNDTIMEO) ends
# its wait on an IPPROTO_SMC socket. The port of an SMC socket is the one of the
# TCP socket it carries, so the SMC socket's own reads 0 before and after every
# send, as an unbound socket's does when its implicit bind fails, which send
# raises as EAGAIN. A build that takes the SMC socket for an unbound one raises.
#
# The peer is a TCP listener that accepts and never reads. It does not speak SMC,
# so the connection falls back to TCP on every host, and the script accepts nothing
# on an SMC socket: smc_accept_dequeue writes through the file of the socket that
# accepts a connection that fell back, and a kernel socket has none. The timeout is
# set before the connect, which copies it to the TCP socket the send waits on; set
# after, it would leave that wait with no end.
#
# The test loads the smc module where the host has not, and unloads it at the end.
# It skips where the kernel's configuration lacks CONFIG_SMC, where the module does
# not load, and before v6.11, which has no IPPROTO_SMC.
#
# Usage: sudo bash tests/socket/smc.sh

SCRIPT="tests/socket/smc"
MODULE="luasocket"
CASE="socket smc: a send a send timeout ends answers false"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"
source "$(dirname "$(readlink -f "$0")")/protocol.sh"

cleanup() {
	lunatik stop "$SCRIPT" 2> /dev/null
	protocol_down
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 1

cat /sys/module/$MODULE/refcnt > /dev/null 2>&1 || skip_script "$MODULE not loaded"
protocol_up smc CONFIG_SMC INET_SMC

if run_test "$SCRIPT"; then
	ktap_pass "$CASE"
else
	ktap_fail "$CASE"
fi

ktap_totals

