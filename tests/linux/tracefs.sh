#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests linux.tracing against the tracing_on files of tracefs, which the shell
# reads between two runs of the script, each run a linux.tracing(<on>) with the
# boolean the module ONMOD holds. The host's file, /sys/kernel/tracing/tracing_on,
# reads 0 after a linux.tracing(false), 0 still after a second one, on a state
# already off, and 1 after a linux.tracing(true). INSTANCE, a trace instance the
# test makes, has a tracing_on of its own, which a linux.tracing(false) leaves at
# 1. The shell then writes 0 to the host's file after a linux.tracing(true) and 1
# after a linux.tracing(false), and linux.tracing() answers each in a run of
# READER. tests/linux/tracing reads the state back through linux.tracing alone.
#
# tracing_on is the whole host's: the test turns it off for as long as four runs
# of a script take, and its exit trap writes back the state it found, on a failure
# and on a signal too. Skips where tracefs is not mounted at /sys/kernel/tracing or
# makes no instance.
#
# Usage: sudo bash tests/linux/tracefs.sh

SCRIPT="tests/linux/tracefs"
READER="tests/linux/tracefs_read"
ONMOD="/lib/modules/lua/tests/linux/tracefs_on.lua"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

INSTANCE="$TRACING/instances/lunatik_tracefs"

found=$(cat "$TRACING/tracing_on" 2>/dev/null)

cleanup() {
	# before the restore: a run of the script that outlives a killed test then fails its require, and sets nothing
	rm -f "$ONMOD"
	lunatik stop "$SCRIPT" 2>/dev/null
	lunatik stop "$READER" 2>/dev/null
	[ -n "$found" ] && echo "$found" > "$TRACING/tracing_on"
	rmdir "$INSTANCE" 2>/dev/null
}
trap cleanup EXIT
cleanup

# tracing <on>: a run of the script calls linux.tracing(<on>)
tracing() {
	echo "return {on = $1}" > "$ONMOD"
	run_script "$SCRIPT"
	lunatik stop "$SCRIPT"
}

# shows <directory> <state> <case>: passes the case where the directory's tracing_on reads <state>
shows() {
	local state
	state=$(cat "$1/tracing_on")
	if [ "$state" = "$2" ]; then
		ktap_pass "$3"
	else
		ktap_fail "$3"
		comment "$1/tracing_on reads $state, not $2"
	fi
}

# answers <state> <on> <case>: passes the case where linux.tracing() answers <on> once the shell wrote <state>
answers() {
	local output
	echo "$1" > "$TRACING/tracing_on"
	echo "return {on = $2}" > "$ONMOD"
	output=$(lunatik run "$READER" 2>&1)
	if [ -z "$output" ]; then
		ktap_pass "$3"
	else
		ktap_fail "$3"
		comment "$output"
	fi
	lunatik stop "$READER" 2>/dev/null
}

ktap_header
ktap_plan 7

[ -n "$found" ] || skip_script "linux/tracefs: tracefs is not mounted at $TRACING"
mkdir "$INSTANCE" 2>/dev/null || skip_script "linux/tracefs: cannot make a trace instance"

mark_dmesg
tracing true # the host may have tracing off
tracing false
shows "$TRACING" 0 "linux/tracefs: tracing_on reads 0 after linux.tracing(false)"
shows "$INSTANCE" 1 "linux/tracefs: an instance's own tracing_on stays at 1 after linux.tracing(false)"
tracing false
shows "$TRACING" 0 "linux/tracefs: tracing_on stays at 0 after linux.tracing(false) on a state already off"
tracing true
shows "$TRACING" 1 "linux/tracefs: tracing_on reads 1 after linux.tracing(true)"
answers 0 false "linux/tracefs: linux.tracing() answers false once the shell wrote 0 to tracing_on"
tracing false # the 1 the shell writes then differs from the last state a script set
answers 1 true "linux/tracefs: linux.tracing() answers true once the shell wrote 1 to tracing_on"

check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

