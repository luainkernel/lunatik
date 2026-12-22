#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests that socket.new() refuses an SMC socket, by its family, AF_SMC, and from
# v6.11 by its protocol, IPPROTO_SMC on AF_INET and AF_INET6. An accept on an SMC
# listener writes through the file of the socket it accepts into when the
# connection fell back to TCP, and a kernel socket has none. The script listens
# and accepts on no SMC socket, so a build without the refusal fails the case and
# does not reach that write.
#
# Usage: sudo bash tests/socket/smc.sh

SCRIPT="tests/socket/smc"
MODULE="luasocket"
CASE="socket smc: socket.new refuses an SMC socket"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" 2> /dev/null
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 1

cat /sys/module/$MODULE/refcnt > /dev/null 2>&1 || skip_script "$MODULE not loaded"

if run_test "$SCRIPT"; then
	ktap_pass "$CASE"
else
	ktap_fail "$CASE"
fi

ktap_totals

