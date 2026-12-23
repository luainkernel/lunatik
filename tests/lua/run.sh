#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Holds the vendored Lua to the contract the README documents, which the kernel
# patch produces and no other suite asserts: a lost guard compiles and the rest
# of the suite stays green, so a bump of lua/ is read against these. util holds
# the util module to its documentation on that Lua's stack, report,
# report_cut and report_unskipped hold run_test to failing on a case that
# failed and naming it, and raise holds test to naming the line that raised.
#
# floats:      no float literal, no '^', integer '/' on constants, registers
#              and coerced strings, no __div or __pow, no libm, no float
#              conversion in string.format or string.pack.
# identifiers: _VERSION, collectgarbage("count") in bytes, package.path, no
#              cpath and require through the kernel symbol table, the io
#              shape, and the entry points a module cannot carry.
# require:     a require finds a binding before a Lua file of its name,
#              device.lua in this directory. A softirq and a hardirq runtime
#              resumed past their body, the armed state a hook calls from,
#              get back a module the body loaded and are refused, with "not
#              allowed once the runtime is armed", a require of a binding or
#              of a Lua library the body did not load, package.loadlib and
#              package.searchpath, since opening a file sleeps and loading a
#              binding takes a module reference an atomic allocation can
#              leak; the body allows them, and called by pcall
#              package.searchpath, with a name and no path, raises "bad
#              argument #2 to 'package.searchpath'" and package.loadlib, with
#              no argument, "bad argument #1 to 'package.loadlib'", the names
#              a process runtime gives them, and package.searchpath called in
#              the body with a name and no path raises "bad argument #2 to
#              'searchpath'" after the body's file and line,
#              where a build that calls them through lua_call names them '?'
#              and gives no line. The body empties package.path, so a
#              build without the refusal opens no file from the callback and
#              answers "not found" there, as the body's own require does. The
#              body and the callback are refused require("io") with "'io':
#              process-context class in interrupt-context runtime"; without
#              that refusal the body of a module build answers "not found"
#              and that of a built-in one gets io. The callback's loadfile
#              returns the armed refusal and its dofile raises it; both are
#              called without a name, which the body answers with "cannot
#              open" and for which a build without the refusal opens no file
#              either.
# loadfile:    loadfile, dofile and require of a directory, which the kernel
#              opens and refuses to read, answer the errno's name, EINVAL,
#              as a failed kernel call raises it; for a path the kernel does
#              not open, loadfile returns, and dofile raises, "cannot open
#              <file>: " and the errno's name, ENOENT for a missing file and
#              ENOTDIR for one under a regular file.
# patterns:    a pattern nests at most 32 levels: 31 optional items match in
#              string.find, match, gmatch and gsub, and 32 raise "pattern too
#              complex" in each; 15 captures and an optional item match and
#              16 captures raise, a capture taking two levels. A build without
#              the bound recurses 33 levels, harmlessly, and matches.
# util:        bin2hex encodes every byte value in a string of 2048 bytes,
#              past the 200 slots of LUAI_MAXSTACK, and hex2bin decodes it back
#              from either case; each returns the string alone, the empty string
#              included, and hex2bin refuses an odd length and a character that
#              is not a hexadecimal digit with "invalid hexadecimal string".
# report:      a case of tests/lib.lua's test raises ELOOP at level 0, which
#              carries no position, as an errno a binding raises: run_test
#              fails the script, and what it prints carries the line test
#              prints for the case, FAIL, the case's name and ELOOP, a tab
#              between them. Where run_test's pattern misses that line, or
#              test prints another, run_test prints the traceback alone, which
#              names neither the case nor its error.
# report_cut:  the same with an error of 5120 bytes, past the 1021 a print
#              leaves in a record of the kernel's log (PRINTKRB_RECORD_MAX, 1024,
#              less the terminator and KERN_CONT's two bytes): the traceback
#              test prints last is cut, and the FAIL line alone fails the
#              script. A run_test that fails on KTAP_ERRORS alone passes it.
#              A line KTAP_ERRORS matches, as the traceback's do where the
#              record is not cut, fails the case, which then proves nothing of
#              the FAIL line.
# raise:       a case of test raises ELOOP at level 0, and the traceback under
#              its FAIL line names the line of that raise, where one taken
#              after pcall names the call of test alone. A raise of true fails
#              its case with "true" as the error, and a memory error, for which
#              Lua calls no message handler, fails its own with no traceback of
#              an earlier raise. The skip function gets the error as raised,
#              with no traceback behind it.
# report_unskipped: the same as report with a skip function, the third argument
#              of test, that answers nothing for the error: test still prints
#              the FAIL line. A test that reports every error of a case with a
#              skip function as skipped prints SKIP, and run_test passes the
#              script.
#
# Usage: sudo bash tests/lua/run.sh

DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"

TESTS="floats identifiers require loadfile patterns util"
REPORTS="report report_cut report_unskipped"
TOTAL=$(echo $TESTS $REPORTS raise | wc -w)

cleanup()
{
	for t in $TESTS $REPORTS raise; do
		lunatik stop "tests/lua/$t" > /dev/null 2>&1
	done
}

trap cleanup EXIT
cleanup

ktap_header
ktap_plan $TOTAL

for t in $TESTS; do
	if run_test "tests/lua/$t"; then
		ktap_pass "lua/$t"
	else
		ktap_fail "lua/$t"
	fi
done

for t in $REPORTS; do
	if output=$(run_test "tests/lua/$t") || ! grep -qF $'FAIL\ta case that fails on purpose\tELOOP' <<< "$output"; then
		[ -n "$output" ] && echo "$output"
		ktap_fail "lua/$t"
	elif [ "$t" = report_cut ] && grep -qE "$KTAP_ERRORS" <<< "$output"; then
		echo "$output"
		ktap_fail "lua/$t: a line beside the FAIL one fails the script too"
	else
		ktap_pass "lua/$t"
	fi
done

line=$(grep -nF 'error("ELOOP", 0)' /lib/modules/lua/tests/lua/raise.lua | cut -d: -f1)
expected=$'a raise of true\ttrue\na raise with no position\tELOOP\na memory error\tnot enough memory'
if ! output=$(run_test tests/lua/raise) &&
	[ "$(grep -o $'FAIL\t.*' <<< "$output" | cut -f2,3)" = "$expected" ] &&
	[ "$(grep -cF "tests/lua/raise.lua:$line:" <<< "$output")" -eq 1 ]; then
	ktap_pass "lua/raise"
else
	[ -n "$output" ] && echo "$output"
	ktap_fail "lua/raise"
fi

ktap_totals

