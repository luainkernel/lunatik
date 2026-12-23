#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# The mark as an object: found by path, stopped on its own, and taken by the
# watch that placed it.
#
# marks.lua marks two files, asks the watch for each of them back, for one of
# them again once its mask was set, marks that one a second time and expects the
# refusal, and stops the other, whose handle must raise afterwards but for a
# second stop, which does nothing; a mark held in a to-be-closed variable is gone
# once its scope ends. The shell then reads both files, so a mark that survived
# its stop shows as an event and the remaining one proves the watch is still
# delivering.
# stopped.lua marks two files and stops the watch, which must leave neither the
# marks nor a usable handle, and a mark's stop afterwards does nothing.
#
# Both run twice in a row, and each round counts the events rather than looking
# for one: a mark or a group leaked by the first round delivers a second line
# in the second, which a presence test would read as a pass.
#
# Usage: sudo bash tests/fsnotify/marks.sh

SCRIPT="tests/fsnotify/marks"
STOPPED="tests/fsnotify/stopped"
SCRATCH="/tmp/lunatik-fsnotify"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" 2>/dev/null
	lunatik stop "$STOPPED" 2>/dev/null
	rm -rf "$SCRATCH"
}
trap cleanup EXIT
cleanup

mkdir -p -m 0700 "$SCRATCH"
: > "$SCRATCH/kept"
: > "$SCRATCH/dropped"

ktap_header
ktap_plan 9

for round in 1 2; do
	mark_dmesg
	run_script "$SCRIPT"
	cat "$SCRATCH/kept" > /dev/null
	cat "$SCRATCH/dropped" > /dev/null
	marked=$(dmesg_since)
	lunatik stop "$SCRIPT" 2>/dev/null

	mark_dmesg
	run_script "$STOPPED"
	cat "$SCRATCH/kept" > /dev/null
	cat "$SCRATCH/dropped" > /dev/null
	stopped=$(dmesg_since)
	lunatik stop "$STOPPED" 2>/dev/null

	found=$(echo "$marked" | grep -cF "fsnotify marks test pass:")
	[ "$found" -eq 8 ] || \
		fail "round $round: find: $(echo "$marked" | grep -F 'fsnotify marks test' | tr '\n' ';')"
	ktap_pass "round $round: find returns the mark, also once its mask was set, nil where there is none, nil after stop; a second mark is refused; a stopped mark's handle raises, a second stop does nothing, and a to-be-closed mark is stopped"

	kept=$(echo "$marked" | grep -cF "marks test: open $SCRATCH/kept")
	[ "$kept" -eq 1 ] || fail "round $round: the kept mark delivered $kept events, expected 1"
	ktap_pass "round $round: the mark that stays delivers once"

	echo "$marked" | grep -qF "marks test: open $SCRATCH/dropped" && \
		fail "round $round: a stopped mark still delivered"
	ktap_pass "round $round: a stopped mark delivers nothing"

	echo "$stopped" | grep -qF "fsnotify marks test pass: stop takes every mark" || \
		fail "round $round: stop: $(echo "$stopped" | grep -F 'fsnotify marks test' | tr '\n' ';')"
	echo "$stopped" | grep -qF "event after stop" && \
		fail "round $round: an event arrived after stop"
	ktap_pass "round $round: stop removes every mark and leaves no usable handle"

	errs=$(printf '%s\n%s\n' "$marked" "$stopped" | grep -E "$KTAP_ERRORS" || true)
	[ -n "$errs" ] && fail "round $round: Lua error in kernel: $errs"
done

ktap_pass "no Lua errors in kernel"

ktap_totals

