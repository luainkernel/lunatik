#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests netlink.message: builds a message with attributes and parses it back,
# asserting the round-trip preserves the message type and attribute values;
# and the edges: malformed wire data parses to nothing (never raises), empty
# attribute sets round-trip empty, and a non-u32 number value raises; and that
# a parse given no position starts at the body's first byte. An attribute body
# whose last attribute is malformed, cut inside its header or its payload, or
# with an nla_len shorter than the header or past the end of the body, parses to
# the attribute before it alone and never raises, from the body's first byte and
# from a position past it. A whole message followed by one with an nlmsg_len
# shorter than the header parses to the first alone and never raises.
#
# Usage: sudo bash tests/netlink/message.sh

SCRIPT="tests/netlink/message"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" 2>/dev/null
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 8

mark_dmesg
run_script "$SCRIPT"

# before check_dmesg, which ends the test on the error a failed case logs
for name in "a body cut inside an attribute's header" "a body cut inside an attribute's payload" \
	"an nla_len shorter than the attribute header" "an nla_len past the end of the body" \
	"an nlmsg_len shorter than the message header"; do
	if passed "$name"; then ktap_pass "message: $name"; else ktap_fail "message: $name"; fi
done
check_dmesg || { ktap_totals; exit 1; }

dmesg | grep -q "netlink message: round-trip ok" || fail "message round-trip failed"
ktap_pass "message: nlmsghdr/nlattr build and parse round-trip"

dmesg | grep -q "netlink message: edge cases ok" || fail "message edge cases failed"
ktap_pass "message: malformed and empty edges"

dmesg | grep -q "netlink message: default position ok" || fail "attrs with no position failed"
ktap_pass "message: attrs parses from the first byte when given no position"

ktap_totals

