#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# A monitored method's argument error reads as an unmonitored one's, and any other raise is left whole.
#
# lunatik_monitor calls the method under lua_pcall from C, where luaL_argerror finds neither
# its name, nor the colon it was called with, nor the script's line, and writes "bad argument
# #2 to '?'"; the monitor raises it again from the frame the script called. name.lua reads each
# raise whole:
#
# - a fifo's pop past the capacity, through pcall(queue.pop, queue, ...), which counts self and
#   has neither name nor line: "bad argument #2 to '?' (out of bounds)". Called with a colon, it
#   is "bad argument #1 to 'pop'" after the script's position, with a dot #2, and on a closed
#   fifo "calling 'pop' on bad self (closed object)". The position is the one error() gives on
#   the same line, none in a stripped chunk;
# - getpeername of an unconnected socket called with a colon: "ENOTCONN", with no position;
# - resume, a monitored method, of a runtime of name_raise.lua, whose body raises the message it
#   is handed: "ready?" and "bad argument #2 to '?' (ready)", each with the newline resume
#   appends and its "?" as the body wrote it;
# - resume handed a number: "bad argument #1 to 'resume' (invalid object)", after the script's
#   position; and of a body that returns one: the same with no position, counted among the values
#   the body gave.
#
# Usage: sudo bash tests/monitor/name.sh

SCRIPT="tests/monitor/name"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() { lunatik stop "$SCRIPT" 2>/dev/null; }
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 10

mark_dmesg
run_script "$SCRIPT"
lunatik stop "$SCRIPT" > /dev/null

for case in \
	"a monitored method called from C raises with no name and no line" \
	"a colon call's argument error leaves self out of the count and gives the script's line" \
	"a dot call's argument error counts self and gives the script's line" \
	"a colon call on a closed object names it as a bad self" \
	"a kernel call's failure reaches a colon call as the errno's bare name" \
	"a resumed runtime's message reaches the caller of resume whole" \
	"a resumed runtime's argument error reaches the caller of resume whole" \
	"resume numbers a value it cannot carry in among the values it was given" \
	"resume numbers a value it cannot carry back among the values the body gave"; do
	passed "$case" || fail "$case: $(dmesg_since | grep -F "$case")"
	ktap_pass "$case"
done

check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

