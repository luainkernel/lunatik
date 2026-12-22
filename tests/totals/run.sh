#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# What tests/run.sh reads of a suite, its totals and its exit status. Each case writes the script
# of one suite and holds the exit status of the run, its grand totals and the line that names a
# suite that failed without counting it:
# - a suite that exits 1 before its totals, one with a syntax error, one that is killed and one
#   that exits 1 after totals with no failure, as a suite of several scripts does when one of them
#   dies: each is named and counted as one failure, and the run exits 1;
# - a suite that counted its own failures and exits 1: those alone are counted;
# - a suite skipped whole, which exits 0: no failure is counted, and the run exits 0.
# Nothing is loaded: a copy of tests/run.sh runs over a directory where every other suite is empty.
#
# Usage: sudo bash tests/totals/run.sh

DIR="$(dirname "$(readlink -f "$0")")"
SUITE=cli

source "$DIR/../lib.sh"

TMP=$(readlink -f "$(mktemp -d)") || exit 1
trap 'rm -rf "$TMP"' EXIT

# held <case> <script> <exit> <grand totals> [<exit of the suite the run names>]
held() {
	local output status got want
	echo "$2" > "$TMP/$SUITE/run.sh"
	output=$(bash "$TMP/run.sh" 2>&1)
	status=$?
	got="$(grep -E '^# (FAIL|Grand Totals):' <<< "$output") exit:$status"
	want="${5:+# FAIL: $TMP/$SUITE/run.sh exited $5 with no failure counted$'\n'}# Grand Totals: $4 exit:$3"
	if [ "$got" = "$want" ]; then
		ktap_pass "$1"
	else
		comment "wanted $want"
		comment "got $got"
		ktap_fail "$1"
	fi
}

ktap_header
ktap_plan 6

cp "$DIR/../run.sh" "$TMP"
for suite in "$DIR"/../*/; do
	suite=$TMP/$(basename "$suite")
	mkdir "$suite"
	: > "$suite/run.sh"
done

held "a suite that exits 1 before its totals" 'exit 1' 1 "pass:0 fail:1 skip:0" 1
held "a suite with a syntax error" 'if then' 1 "pass:0 fail:1 skip:0" 2
held "a suite that is killed" 'kill -KILL $$' 1 "pass:0 fail:1 skip:0" 137
held "a suite that exits 1 after totals with no failure" 'echo "# Totals: pass:2 fail:0 skip:0"; exit 1' \
	1 "pass:2 fail:1 skip:0" 1
held "a suite that counted its own failures" 'echo "# Totals: pass:1 fail:2 skip:0"; exit 1' \
	1 "pass:1 fail:2 skip:0"
held "a suite skipped whole" 'echo "# Totals: pass:0 fail:0 skip:3"' 0 "pass:0 fail:0 skip:3"

ktap_totals

