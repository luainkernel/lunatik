#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests the name runner.spawn gives its thread: the last two components of the
# script's path, whatever characters they carry. A script whose name has an
# underscore must not name its thread after the text past it, which is what an
# operator would then find in ps and in the kernel log.
#
# - a hyphen and a period stay in the name as the underscore does, in the
#   script's component and in the directory's: no directory of the install
#   carries either, so the test makes one that holds a copy of my_body;
# - a script with no directory names its thread after its one component: the
#   install keeps every test script under tests/<suite>, so the test makes a
#   copy of my_body at the top of the script root;
# - a name longer than 15 characters is cut there in the task's comm and whole
#   in /proc/<pid>/comm while the body runs, a case that skips outside the
#   initial pid namespace, whose pids task:pid() returns;
# - the body of tests/thread/shouldstop, the longer name, runs until the stop,
#   and the others return at once, the thread object keeping the task readable.
#
# Usage: sudo bash tests/runtime/spawn_name.sh

CHECK="tests/runtime/spawn_name"
UNDERSCORE="tests/runtime/my_body"
PUNCTUATED="tests/runtime/my-dir.d/a-b.c"
TOPLEVEL="spawn_toplevel"
LONG="tests/thread/shouldstop"
SCRIPTS=("$UNDERSCORE" "$PUNCTUATED" "$TOPLEVEL" "$LONG")
MADE="/lib/modules/lua/tests/runtime/my-dir.d"
TOPMADE="/lib/modules/lua/$TOPLEVEL.lua"
WHOLE="spawn: /proc/<pid>/comm shows the whole of a longer name while the body runs"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup()
{
	lunatik stop "$CHECK" "${SCRIPTS[@]}" > /dev/null 2>&1
	rm -rf "$MADE" "$TOPMADE"
}

# named <read> <expected> <description>
named()
{
	if [ "$1" = "$2" ]; then
		ktap_pass "$3"
	else
		ktap_fail "$3: it is named '$1'"
	fi
}

trap cleanup EXIT
cleanup

mkdir "$MADE" && cp "/lib/modules/lua/$UNDERSCORE.lua" "$MADE/a-b.c.lua"
cp "/lib/modules/lua/$UNDERSCORE.lua" "$TOPMADE"

ktap_header
ktap_plan 5

mark_dmesg
for script in "${SCRIPTS[@]}"; do
	output=$(lunatik spawn "$script" 2>&1)
	[ -n "$output" ] && comment "$script: $output"
done
run_script "$CHECK"

declare -A pid comm
while read -r script id name; do
	pid[$script]=$id
	comm[$script]=$name
done < <(dmesg_since | sed -n 's/.*spawn name: //p')
shown=$(cat "/proc/${pid[$LONG]}/comm" 2> /dev/null)
cleanup
check_dmesg || { ktap_totals; exit 1; }

named "${comm[$UNDERSCORE]}" "runtime/my_body" \
	"spawn: a script whose name carries an underscore names its thread after its last two components"
named "${comm[$PUNCTUATED]}" "my-dir.d/a-b.c" \
	"spawn: a script whose name and directory carry a hyphen and a period names its thread after its last two components"
named "${comm[$TOPLEVEL]}" "$TOPLEVEL" "spawn: a script with no directory names its thread after its one component"
named "${comm[$LONG]}" "thread/shouldst" "spawn: a task's comm holds the first 15 characters of a longer name"
if initpidns; then
	named "$shown" "thread/shouldstop" "$WHOLE"
else
	ktap_skip "$WHOLE: suite runs in a pid namespace of its own"
fi

ktap_totals

