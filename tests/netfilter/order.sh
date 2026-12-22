#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# netfilter.register gives the kernel its hook last, so that a registration that
# raises for lack of memory leaves none there with no callback.
#
# order.lua registers two hooks, one call after the other, with its collector
# stopped. Kprobes on the entry of luanetfilter_lregister, on nf_register_net_hook
# and on lunatik_lua_rawsetp, the symbol lunatik_prefix.h gives lua_rawsetp, which
# writes the registry and raises where it cannot grow it, are read in the order
# they ran: from the kernel taking the first hook to the second call, nothing may
# have written the registry. Every step that prepares a hook, its skb and its
# handle among them, ends in such a write. A percpu set is read the same way in
# its first runtime, which registers the hooks the others share. The order is read
# and no allocation is failed, since the kernel lets one of Lua's be failed only
# where it is built with CONFIG_FAILSLAB.
#
# Usage: sudo bash tests/netfilter/order.sh

SCRIPT="tests/netfilter/order"
MODULE="luanetfilter"
CALLED="lunatik_order/luanetfilter_lregister"
HOOKED="lunatik_order/nf_register_net_hook"
WRITTEN="lunatik_order/lunatik_lua_rawsetp"
PROBES=("$CALLED" "$HOOKED" "$WRITTEN")

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

unprobe()
{
	local probe
	for probe in "${PROBES[@]}"; do
		kprobe_remove "$probe"
	done
}

cleanup()
{
	lunatik stop "$SCRIPT" > /dev/null 2>&1
	unprobe
}
trap cleanup EXIT
cleanup

# the registry writes from the kernel taking the first hook to the next call; nothing where either did not run
writes_past_hook()
{
	awk -v called="${CALLED#*/}:" -v hooked="${HOOKED#*/}:" -v written="${WRITTEN#*/}:" '
		!/comm="lunatik"/ { next }
		$5 == hooked { taken = 1 }
		$5 == written && taken { writes++ }
		$5 == called && taken { print writes + 0; exit }
	' "$TRACING/instances/${CALLED%%/*}/trace"
}

# hooked_last <label> [<runtime option>]
hooked_last()
{
	local probe writes
	for probe in "${PROBES[@]}"; do
		kprobe_place "$probe" "${probe#*/}"' comm=$comm' || skip_script "netfilter/order: couldn't probe ${probe#*/}"
	done
	run_script --context=softirq $2 "$SCRIPT"
	lunatik stop "$SCRIPT" > /dev/null 2>&1
	writes=$(writes_past_hook)
	unprobe
	[ -n "$writes" ] || fail "$1: the two registrations were not traced"
	[ "$writes" -eq 0 ] || fail "$1: $writes registry writes, each of which may raise, once the kernel had the hook"
	ktap_pass "$1: netfilter.register writes nothing to the registry once the kernel has the hook"
}

[ -e /sys/module/$MODULE ] || skip_script "netfilter/order: $MODULE not loaded"

ktap_header
ktap_plan 3

mark_dmesg
hooked_last "plain"
hooked_last "percpu" --percpu
check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

