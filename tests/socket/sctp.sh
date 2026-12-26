#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests that socket:send() raises EAGAIN when the implicit bind of an SCTP socket
# finds no free port. SCTP binds in its own sendmsg, not where the other inet
# protocols do, and reports the failure as the EAGAIN a send timeout ends with,
# which send answers with false. The sender is a one-to-many socket
# (SOCK_SEQPACKET) whose port range, narrowed with IP_LOCAL_PORT_RANGE, is the one
# port another SCTP socket is bound to. A build that reads the socket as bound
# answers false.
#
# The test loads the sctp module where the host has not, and unloads it at the
# end. It skips where the kernel's configuration lacks CONFIG_IP_SCTP and where
# the module does not load.
#
# Usage: sudo bash tests/socket/sctp.sh

SCRIPT="tests/socket/sctp"
MODULE="luasocket"
CASE="socket sctp: a send whose implicit bind finds no free port raises EAGAIN"
LOADED=0

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

isloaded() { [ -e /sys/module/sctp/initstate ]; } # a built-in module has no initstate

cleanup() {
	lunatik stop "$SCRIPT" 2> /dev/null
	# the kernel frees a closed SCTP socket, which holds the module, after an RCU grace period
	[ "$LOADED" -eq 0 ] || awaited rmmod sctp 2> /dev/null
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 1

cat /sys/module/$MODULE/refcnt > /dev/null 2>&1 || skip_script "$MODULE not loaded"
lacks CONFIG_IP_SCTP && skip_script "sctp: needs CONFIG_IP_SCTP"
isloaded || { modprobe sctp 2> /dev/null && isloaded && LOADED=1; }
grep -q "^SCTP " /proc/net/protocols || skip_script "sctp: this kernel registers no SCTP protocol"

if run_test "$SCRIPT"; then
	ktap_pass "$CASE"
else
	ktap_fail "$CASE"
fi

ktap_totals

