#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests the name runner.spawn gives its thread: the last two components of the
# script's path, whatever characters they carry. A script whose name has an
# underscore must not name its thread after the text past it, which is what an
# operator would then find in ps and in the kernel log.
#
# - a hyphen and a period stay in the name as the underscore does, in the
#   script's part and in the directory's, no directory of the install has
#   either, so the test makes one below the suite's, so that its thread's name
#   leaves out more than first component;
# - a script with no dir names its thread after its one component: the
#   install keeps every test script under tests/<suite>, so the case spawns
#   `class`, a lib at the top of the script root that runs with no arg;
# - a name over 15 characters is cut there in the task's comm and whole in
#   /proc/<pid>/comm while the body runs, a case that skips outside the initial
#   pid namespace, whose pids task:pid() returns.
#
# the other bodies return at once, the thread object keeping the task readable.
#
# Usage: sudo bash tests/runtime/spawn_name.sh

CHECK="tests/runtime/spawn_name"
UNDERSCORE="tests/runtime/my_body"
HYPHEN="tests/runtime/my-body"
PERIOD="tests/runtime/my.body"
DIRECTORY="tests/runtime/my-dir.d/body"
TOPLEVEL="class"
LONG="tests/runtime/longsleeper"
SCRIPTS=("$UNDERSCORE" "$HYPHEN" "$PERIOD" "$DIRECTORY" "$TOPLEVEL" "$LONG")
MADE="/lib/modules/lua/tests/runtime/my-dir.d"
WHOLE="spawn: /proc/<pid>/comm shows the whole of a longer name while the body runs"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup()
{
	lunatik stop "$CHECK" "${SCRIPTS[@]}" > /dev/null 2>&1
	rm -rf "$MADE"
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

mkdir "$MADE" && cp "/lib/modules/lua/$UNDERSCORE.lua" "$MADE/body.lua"

ktap_header
ktap_plan 7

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
named "${comm[$HYPHEN]}" "runtime/my-body" \
	"spawn: a script whose name carries a hyphen names its thread after its last two components"
named "${comm[$PERIOD]}" "runtime/my.body" \
	"spawn: a script whose name carries a period names its thread after its last two components"
named "${comm[$DIRECTORY]}" "my-dir.d/body" \
	"spawn: a script whose directory carries a hyphen and a period names its thread after its last two components"
named "${comm[$TOPLEVEL]}" "class" "spawn: a script with no directory names its thread after its one component"
named "${comm[$LONG]}" "runtime/longsle" "spawn: a task's comm holds the first 15 characters of a longer name"
if initpidns; then
	named "$shown" "runtime/longsleeper" "$WHOLE"
else
	ktap_skip "$WHOLE: suite runs in a pid namespace of its own"
fi

ktap_totals

