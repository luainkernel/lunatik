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
# again, in a sysctl of an integer, whose rest only the bytes read ahead hold, and in /dev/urandom,
# which keeps no position. A file:write after a file:read with no seek between them lands where the
# script is, by a count and by a read("n") that pushed a character back, or at the end of a file
# opened to append, and the read after it goes on from the end of what was written. Then runs
# errno.sh, fault.sh and owner.sh, on what a failed operation answers.
#
# Usage: sudo bash tests/io/run.sh

SCRIPT="tests/io/test"
SCRIPT_IRQ="tests/io/irq"
TMPFILE="/tmp/lunatik_io_test"
DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" 2>/dev/null
	lunatik stop "$SCRIPT_IRQ" 2>/dev/null
	rm -f "$TMPFILE"
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 3

mark_dmesg
run_script "$SCRIPT"
lunatik stop "$SCRIPT"
check_dmesg || { ktap_totals; exit 1; }

ktap_pass "io: open/read/write/seek/lines/type and edge cases"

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

