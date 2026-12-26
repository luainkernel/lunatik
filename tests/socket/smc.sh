#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests that socket.new() refuses an SMC socket, by its family, AF_SMC, and from
# v6.11 by its protocol, IPPROTO_SMC on a stream socket of AF_INET and AF_INET6.
# An accept on an SMC listener writes through the file of the socket it accepts
# into when the connection fell back to TCP, and a kernel socket has none. The
# script listens and accepts on no SMC socket, so a build without the refusal
# fails the case and does not reach that write.
#
# A protocol 256 that names no SMC socket is the kernel's to answer: the AF_PACKET
# ethertype that socket.new hands the kernel as 256 is not refused, where a build
# that reads the protocol without its family refuses it, nor is the raw socket of
# protocol 256 the kernel makes on AF_INET and AF_INET6, where a build that reads
# the protocol without its type refuses it.
#
# Usage: sudo bash tests/socket/smc.sh

SCRIPT="tests/socket/smc"
MODULE="luasocket"
CASE="socket smc: socket.new refuses an SMC socket, and no other of protocol 256"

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

