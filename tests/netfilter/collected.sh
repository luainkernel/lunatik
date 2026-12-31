#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# A netfilter handle the collector takes leaves no skb in its runtime, so the
# stop of the runtime frees the skbs of the hooks still registered and no other.
#
# - collected.lua registers from the deepest level of a recursion through pcall
#   upwards until a level has room for the call, from eight starting depths, so
#   that a registration raises "C stack overflow" between the store of its skb
#   and that of its handle, with no allocation failed. Its collector is stopped,
#   and collected_resume.lua resumes it to collect under its lock, with bottom
#   halves off: the release of each handle, and then that of its skb, is left to
#   a kworker, which may not write the registry. A skb a kworker frees shows that
#   a registration raised past the store of it, since a call that raises before
#   that store creates none.
# - collected_again.lua stops a hook and registers it again, several times over,
#   and collects in its body, where the releases run at once. The runtimes of a
#   percpu set share the hook, so each registration replaces the handle before
#   it; a plain runtime keeps each hook, and its handle, until it closes.
#
# Each script prints how many hooks it leaves registered, and a kprobe on
# luaskb_release reads the skbs that the stop of the script, a task of the CLI,
# frees. Both run as a plain runtime and as a percpu set, where the runtime of
# CPU 0 alone registers.
#
# Usage: sudo bash tests/netfilter/collected.sh

RAISED="tests/netfilter/collected"
RESUME="tests/netfilter/collected_resume"
AGAIN="tests/netfilter/collected_again"
MODULE="luanetfilter"
FREED="lunatik_collected/luaskb_release"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup()
{
	lunatik stop "$RESUME" > /dev/null 2>&1
	lunatik stop "$RAISED" > /dev/null 2>&1
	lunatik stop "$AGAIN" > /dev/null 2>&1
	kprobe_remove "$FREED"
}
trap cleanup EXIT
cleanup

# freed <task>: the skbs freed by the tasks whose names start so
freed() { grep -c " ${FREED#*/}: .*comm=\"$1" "$TRACING/instances/${FREED%%/*}/trace"; }
deferred() { [ "$(freed kworker/)" -gt 0 ]; }

run()
{
	kprobe_place "$FREED" 'luaskb_release comm=$comm' || skip_script "netfilter/collected: couldn't probe luaskb_release"
	run_script --context=softirq $2 "$1"
}

resume()
{
	run_script "$RESUME"
	lunatik stop "$RESUME" > /dev/null 2>&1
	awaited deferred
}

# stops <script>: sets $live to the hooks the script reports registered and $left to the skbs its stop frees
stops()
{
	local before
	before=$(freed lunatik)
	lunatik stop "$1" > /dev/null 2>&1
	left=$(($(freed lunatik) - before))
	kprobe_remove "$FREED"
	live=$(dmesg_since | sed -n "s|.*$1: ||p")
}

# collects <label> [<runtime option>]
collects()
{
	local name raised

	mark_dmesg
	name="$1: a netfilter.register that raises past the store of its skb leaves no skb"
	run "$RAISED" $2
	resume && raised=1
	stops "$RAISED"
	if [ "$left" != "$live" ]; then
		ktap_fail "$name: the stop freed $left skbs, for '$live' hooks registered"
	elif [ -z "$raised" ]; then
		ktap_fail "$name: no registration raised past the store of its skb"
	else
		ktap_pass "$name"
	fi

	name="$1: a hook stopped and registered again keeps the skbs of its registered handles alone"
	run "$AGAIN" $2
	stops "$AGAIN"
	if [ "$left" != "$live" ]; then
		ktap_fail "$name: the stop freed $left skbs, for '$live' hooks registered"
	else
		ktap_pass "$name"
	fi
	check_dmesg && ktap_pass "$1: no Lua errors, kernel warnings or oopses"
}

[ -e /sys/module/$MODULE ] || skip_script "netfilter/collected: $MODULE not loaded"

ktap_header
ktap_plan 6

collects "plain"
collects "percpu" --percpu

ktap_totals

