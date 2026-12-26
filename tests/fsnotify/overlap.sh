#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# An event matched by two marks of one watch is delivered once, and not at all
# when one of the two ignores it.
#
# The watch dispatches through the group's handle_event, which the kernel calls
# once per group with the event as raised, rather than once per matching mark
# the way handle_inode_event is called. overlap.lua marks $SCRATCH/watched for
# FS_OPEN and $SCRATCH for FS_OPEN | FS_EVENT_ON_CHILD in the same watch, so an
# open of the file matches both: it must reach the callback exactly once,
# tagged FS_EVENT_ON_CHILD and carrying the entry's name and directory, not once
# without the name for the file's mark and once with it for the directory's.
# Opening the directory itself matches one mark and must still arrive once.
#
# The same watch marks $SCRATCH/exempt for FS_MODIFY ignoring FS_OPEN, so an open
# of it, which the mark on $SCRATCH asks for, must not arrive. It marks
# $SCRATCH/muted for FS_OPEN | FS_EVENT_ON_CHILD ignoring FS_OPEN, so an open of
# $SCRATCH/muted/inside, which the file's own mark asks for, must not either. A
# second watch marks both files for FS_OPEN and must get each open once, so the
# silence is the ignore mask's and not that of an open nobody was told of.
#
# The lines are selected by this shell's pid, so another process opening the
# scratch file in the window cannot be counted as a second delivery.
#
# Usage: sudo bash tests/fsnotify/overlap.sh

SCRIPT="tests/fsnotify/overlap"
SCRATCH="/tmp/lunatik-fsnotify"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" 2>/dev/null
	rm -rf "$SCRATCH"
}
trap cleanup EXIT
cleanup

# the lines a watch's events printed for this shell, those of one mask or all: rows <log> <watch> [<mask>]
rows() { grep -F "fsnotify overlap test note: watch=$2 mask=${3:+$3 }" <<< "$1" | grep -E " pid=$$\$"; }

check() {
	local got
	got=$(sed -n "s/.* $2=\([^ ]*\).*/\1/p" <<< "$1")
	[ "$got" = "$3" ] || fail "$4: $2 = '$got', expected '$3'"
}

# ignored <file> <case>: an open of it reaches the second watch and not the first
ignored() {
	local count log
	mark_dmesg
	exec 3< "$SCRATCH/$1"
	exec 3<&-
	log=$(dmesg_since)
	silent+=$log$'\n'
	[ -z "$(rows "$log" one)" ] || fail "$2: delivered $(rows "$log" one)"
	count=$(rows "$log" other | grep -c .)
	[ "$count" -eq 1 ] || fail "$2: another watch got it $count times"
	ktap_pass "$2, and another watch gets it"
}

mkdir -p -m 0700 "$SCRATCH"
mkdir "$SCRATCH/muted"
: > "$SCRATCH/watched"
: > "$SCRATCH/exempt"
: > "$SCRATCH/muted/inside"

dirino=$(stat -c %i "$SCRATCH")
fileino=$(stat -c %i "$SCRATCH/watched")

ktap_header
ktap_plan 5

mark_dmesg
run_script "$SCRIPT"

exec 3< "$SCRATCH/watched"
exec 3<&-
opened=$(dmesg_since)
lines=$(rows "$opened" one 8000020)
count=$(grep -c . <<< "$lines")
[ "$count" -eq 1 ] || fail "a file matched by two marks was delivered $count times: $(rows "$opened" one 20)"
check "$lines" name watched "a file open"
check "$lines" ino "$fileino" "a file open"
check "$lines" dir "$dirino" "a file open"
ktap_pass "a file marked with its parent arrives once, tagged FS_EVENT_ON_CHILD with its name"

mark_dmesg
exec 3< "$SCRATCH"
exec 3<&-
listed=$(dmesg_since)
count=$(rows "$listed" one 40000020 | grep -c .)
[ "$count" -eq 1 ] || fail "the marked directory's own open was delivered $count times"
ktap_pass "the directory's own open arrives once"

ignored exempt "an open a file's mark ignores does not arrive through its directory's mark"
ignored muted/inside "an open a directory's mark ignores does not arrive through its file's mark"

lunatik stop "$SCRIPT" 2>/dev/null

errs=$(printf '%s\n%s\n%s\n' "$opened" "$listed" "$silent" | grep -E "$KTAP_ERRORS" || true)
[ -n "$errs" ] && fail "Lua error in kernel: $errs"
ktap_pass "no Lua errors in kernel"

ktap_totals

