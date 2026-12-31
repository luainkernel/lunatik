#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests for the io library: open, read, write, seek, lines, type, edge cases, and its absence
# from softirq and hardirq runtimes, which open every library but io. file:seek("cur") counts from
# what the script has read and written, not from what io has read ahead: after a partial read, a
# read("n") that pushed a character back, a write and an append, forward and back across the
# buffer's edge, between a read and a write, in a seq_file, whose content file:seek() does not make
# again, and in a sysctl of an integer, where a read that starts past the first byte gives nothing,
# so only the bytes read ahead hold the rest. In /dev/urandom, which keeps no position, it answers 0.
# A file:write after a file:read with no seek between them, whether a read by a count or a read("n")
# that pushed a character back, lands where the script is; on a file opened to append it lands at the
# end. The read after it goes on from the end of what was written. Then runs errno.sh, fault.sh and
# owner.sh, on what a failed operation answers.
#
# A file is released by the time file:close returns, in the process that loads a script and in a
# kernel thread: reopen.lua is spawned, and its body and then its thread close a file and open it
# again. A FIFO nobody else has open drops its unread bytes at its release, so the second open reads
# what it wrote and not what the first left; the device of single.lua, of another runtime, refuses an
# open with EBUSY until the release of the one before.
#
# Usage: sudo bash tests/io/run.sh

SCRIPT="tests/io/test"
SCRIPT_REOPEN="tests/io/reopen"
SCRIPT_SINGLE="tests/io/single"
SCRIPT_IRQ="tests/io/irq"
TMPFILE="/tmp/lunatik_io_test"
FIFO="/tmp/lunatik_io_test.fifo"
DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" 2>/dev/null
	lunatik stop "$SCRIPT_REOPEN" 2>/dev/null
	lunatik stop "$SCRIPT_SINGLE" 2>/dev/null
	lunatik stop "$SCRIPT_IRQ" 2>/dev/null
	rm -f "$TMPFILE" "$FIFO"
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 7

mark_dmesg
run_script "$SCRIPT"
lunatik stop "$SCRIPT"
check_dmesg || { ktap_totals; exit 1; }

ktap_pass "io: open/read/write/seek/lines/type and edge cases"

mkfifo "$FIFO"
mark_dmesg
run_script "$SCRIPT_SINGLE"
output=$(lunatik spawn "$SCRIPT_REOPEN" 2>&1)
awaited dmesg_reaches "thread device" 1
lunatik stop "$SCRIPT_REOPEN"
lunatik stop "$SCRIPT_SINGLE"
[ -z "$output" ] || comment "$output"
for context in process thread; do
	for file in fifo device; do
		name="io: a $file closed and opened again in a $context finds the first open released"
		if passed "$context $file"; then
			ktap_pass "$name"
		else
			comment "$(dmesg_since | grep -F "$context $file")"
			ktap_fail "$name"
		fi
	done
done
check_dmesg || { ktap_totals; exit 1; }

mark_dmesg
run_script --context=softirq "$SCRIPT_IRQ"
lunatik stop "$SCRIPT_IRQ"
check_dmesg || { ktap_totals; exit 1; }
ktap_pass "io: not available in softirq runtime"

mark_dmesg
run_script --context=hardirq "$SCRIPT_IRQ"
lunatik stop "$SCRIPT_IRQ"
check_dmesg || { ktap_totals; exit 1; }
ktap_pass "io: not available in hardirq runtime"

RESULT=0
ktap_totals || RESULT=1

for t in errno fault owner; do
	echo ""
	bash "$DIR/$t.sh" || RESULT=1
done
exit $RESULT

