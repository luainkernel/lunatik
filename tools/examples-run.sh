#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Runs the examples a change touches, each driven as its README says, and prints a line for each, in
# the words a pull request body takes: whether it ran, only loaded or was not run, and why. Reads on
# stdin the list tools/checks/examples-touched.sh prints, each examples/<name> in it once.
#
# examples/<name>/stimulus.sh drives an example. It is sourced from the top of the tree under `set -e`,
# with these functions of the runner:
#
#     load <script> [spawn | [--context=softirq|hardirq] [--percpu]]   through harness/tools/watchdog.sh
#     fail <why>              ends the stimulus
#     awaited <command>...    runs the command ten times a second until it succeeds, for up to 50 runs
#     klog                    prints what the kernel logged since the example started
#
# A stimulus that reaches its end ran its example, one that fails after a load only loaded it, and one that
# fails before was not run; the last line it printed is the why. However it ends, what load started
# is stopped, the last one first, and then the cleanup it defined runs, if it defined one. It defines
# cleanup only once what cleanup removes is its own.
#
# It runs the installed examples and installs nothing, under harness/tools/lunatik-host, which it takes once
# for the whole list or goes on under when the cycle that calls it holds it. An error the kernel logged
# while an example ran is printed under its line. Exits 0 only when every example ran and none logged one.
#
# Usage: bash tools/checks/examples-touched.sh <file>... | bash tools/examples-run.sh

cd "$(dirname "$(readlink -f "$0")")/.." || exit 1

# sudo closes the descriptor the lock is held on, and the runner would wait for its own cycle
[ -z "$SUDO_USER" ] || { echo "examples-run: run it as the user, it calls sudo where it needs it" >&2; exit 2; }

# lunatik-host holds the lock on descriptor 9, which what it runs inherits
[ /proc/self/fd/9 -ef "${LUNATIK_HOST_LOCK:-/tmp/lunatik-host/lock}" ] ||
	exec bash harness/tools/lunatik-host bash tools/examples-run.sh

load() {
	scripts=("$1" "${scripts[@]}") # before the run, so one interrupted during it is stopped
	sudo bash harness/tools/watchdog.sh "$@" && loaded=1
}

fail() { echo "$*"; exit 1; }

awaited() { for _ in $(seq 50); do "$@" && return 0; sleep 0.1; done; return 1; }

klog() {
	sudo dmesg -x |
		awk -v mark="$mark" 'index($0, mark) { since = ""; next } { since = since $0 "\n" } END { printf "%s", since }'
}

finish() {
	local status=$? script
	set +e
	exec > /dev/null 2>&1 # the last line printed is the stimulus's
	for script in "${scripts[@]}"; do
		sudo lunatik stop "$script"
	done
	declare -F cleanup && cleanup
	[ "$status" -eq 0 ] && exit 0
	exit $((loaded ? 1 : 2))
}

drive() {
	scripts=() loaded=0
	trap finish EXIT
	set -e
	[ -f "$1/stimulus.sh" ] || fail "it has no stimulus.sh"
	source "$1/stimulus.sh"
}

# as check_dmesg of tests/lib.sh reads it: the level tells a thread that died of a bare errno from a benign stop
errors=$(sed -n "s/^KTAP_ERRORS='\(.*\)'$/\1/p" tests/lib.sh)"|^kern *:err *:.*luathread: \["

mapfile -t examples < <(grep -oP '(?<!\S)examples/[\w-]+' | sort -u)
[ ${#examples[@]} -gt 0 ] || echo "examples-run: the list names no example" >&2

status=0
for example in "${examples[@]}"; do
	mark="examples-run $$: $example"
	sudo tee /dev/kmsg <<< "$mark" > /dev/null
	said=$(drive "$example" 2>&1 < /dev/null)
	case $? in
		0) outcome="ran" ;;
		1) outcome="only loaded" ;;
		*) outcome="not run" ;;
	esac
	echo "$example: $outcome: ${said##*$'\n'}"
	logged=$(klog | grep -E "$errors") && sed 's/^/  /' <<< "$logged"
	[ "$outcome" = ran ] && [ -z "$logged" ] || status=1
done
exit $status

