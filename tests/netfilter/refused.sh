#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# A hook the kernel refuses leaves nothing behind, and the same registration is
# accepted once the kernel has room for it.
#
# The kernel takes 1024 hooks on a table and refuses the next with E2BIG
# (nf_hook_entries_grow, net/netfilter/core.c). nft fills the IPv6 output table
# with chains that accept every packet, so an INET hook on LOCAL_OUT is taken on
# IPv4, refused on IPv6 and taken off IPv4 again. refused.lua catches that E2BIG
# and collects, which must free the skb of the refused registration: a kprobe on
# luaskb_release reads that the stop frees none. The stop must unregister nothing
# either, which a kprobe on nf_unregister_net_hook reads, since the kernel's own
# warning for a hook it does not have comes once per boot.
# refused_again.lua registers until it is accepted, and the chains go once it
# reports the first refusal: its stop must unregister one hook. The cases run on
# a plain runtime and on a percpu set, whose runtimes find the refused hook in the
# set and try it again.
#
# Usage: sudo bash tests/netfilter/refused.sh

REFUSED="tests/netfilter/refused"
AGAIN="tests/netfilter/refused_again"
MODULE="luanetfilter"
REPORT="netfilter refused: waiting for room"
FREED="lunatik_refused/luaskb_release"
UNHOOKED="lunatik_refused/nf_unregister_net_hook"
TABLE="lunatik_refused"
LIMIT=1024 # MAX_HOOK_COUNT in net/netfilter/core.c

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

unprobe()
{
	kprobe_remove "$FREED"
	kprobe_remove "$UNHOOKED"
}

empty() { nft delete table ip6 $TABLE 2> /dev/null; }

cleanup()
{
	empty # first: the host shares the full table, and a stop waits for a script that is still loading
	lunatik stop "$REFUSED" > /dev/null 2>&1
	lunatik stop "$AGAIN" > /dev/null 2>&1
	unprobe
}
trap cleanup EXIT
cleanup

# chains <n>: adds n chains on the output hook, or none where the kernel refuses one of them
chains()
{
	local i
	{
		echo "table ip6 $TABLE {"
		for ((i = 0; i < $1; i++)); do
			echo "chain c$1_$i { type filter hook output priority 0; }"
		done
		echo "}"
	} | nft -f - 2> /dev/null
}

# takes the room left, whatever hooks the host has there: each halving goes in where it fits
fill()
{
	local n
	for ((n = LIMIT; n > 0; n /= 2)); do
		chains $n
	done
	nft list table ip6 $TABLE > /dev/null 2>&1 && ! nft "add chain ip6 $TABLE last { type filter hook output priority 0; }" 2> /dev/null
}

make_room()
{
	awaited dmesg_reaches "$REPORT" 1
	empty
}

# the hooks the CLI's task unregistered: the chains are nft's
unhooked() { grep -c " ${UNHOOKED#*/}: .*comm=\"lunatik\"" "$TRACING/instances/${UNHOOKED%%/*}/trace"; }

# refuses <label> [<runtime option>]
refuses()
{
	local freed left hooks room
	kprobe_place "$FREED" 'luaskb_release comm=$comm' || skip_script "netfilter/refused: couldn't probe luaskb_release"
	kprobe_place "$UNHOOKED" 'nf_unregister_net_hook comm=$comm' ||
		skip_script "netfilter/refused: couldn't probe nf_unregister_net_hook"
	fill || skip_script "netfilter/refused: nft couldn't fill the IPv6 output table"

	mark_dmesg
	run_script --context=softirq $2 "$REFUSED"
	freed=$(kprobe_hits "$FREED")
	lunatik stop "$REFUSED" > /dev/null 2>&1
	left=$(($(kprobe_hits "$FREED") - freed))
	hooks=$(unhooked)
	[ "$left" -eq 0 ] || fail "$1: $left skbs of refused registrations stayed until the stop"
	ktap_pass "$1: a hook past the kernel's limit is refused with E2BIG, and its skb does not wait for the stop"
	[ "$hooks" -eq 0 ] || fail "$1: the stop unregistered $hooks hooks the kernel had refused"
	ktap_pass "$1: the stop of a script whose hook was refused unregisters nothing"

	make_room &
	room=$!
	run_script --context=softirq $2 "$AGAIN"
	wait $room
	lunatik stop "$AGAIN" > /dev/null 2>&1
	hooks=$(unhooked)
	unprobe
	dmesg_since | grep -qF "$REPORT" || fail "$1: the first registration was not refused"
	[ "$hooks" -eq 1 ] || fail "$1: the stop unregistered $hooks hooks, not the one accepted after a refusal"
	ktap_pass "$1: a refused registration is accepted once the kernel has room, as one hook"
	check_dmesg && ktap_pass "$1: no Lua errors, kernel warnings or oopses"
}

[ -e /sys/module/$MODULE ] || skip_script "netfilter/refused: $MODULE not loaded"
command -v nft > /dev/null 2>&1 || skip_script "netfilter/refused: nft not available"

ktap_header
ktap_plan 8

refuses "plain"
refuses "percpu" --percpu

ktap_totals

