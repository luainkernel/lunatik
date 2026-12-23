#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# A registration takes its handle's entry in the registry before it stores the
# callback, so the handle's store cannot raise for lack of memory and leave the
# callback registered under a handle no script holds.
#
# Kprobes on lunatik_lua_rawsetp, the core's symbol for the lua_rawsetp that
# writes the registry, and on lunatik_lua_pushboolean, which pushes the flag that
# takes an entry, record the key of each write and which ones store a flag, since
# a nil stored there would take nothing:
#
# - registerobject.lua creates lunatik_registerobject, whose read registers a
#   second device: as a cat opens the first, reads it and closes it, between the
#   write of the file at its open and the one at its close, the registration
#   writes its handle's key with a flag, its driver's, and its handle's again;
# - percpu_netfilter.lua, run as a plain runtime, registers a hook, whose handle
#   is stored under the hook as well: the registration writes the hook's key and
#   its handle's, each with a flag, its options table's, its handle's and the
#   hook's. Skips without luanetfilter.
#
# The order is read and no allocation is failed. Skips where one of the two
# functions cannot be probed.
#
# Usage: sudo bash tests/runtime/registerobject.sh

SCRIPT="tests/runtime/registerobject"
NETFILTER="tests/runtime/percpu_netfilter"
DEVICE="lunatik_registerobject"
GROUP="lunatik_registerobject"
WRITTEN="lunatik_lua_rawsetp"
FLAGGED="lunatik_lua_pushboolean"
KEY="0x[0-9a-f]+"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

TRACE="$TRACING/instances/$GROUP/trace"

cleanup() {
	lunatik stop "$SCRIPT" 2>/dev/null
	lunatik stop "$NETFILTER" 2>/dev/null
	kprobe_remove "$GROUP/$WRITTEN"
	kprobe_remove "$GROUP/$FLAGGED"
}
trap cleanup EXIT
cleanup

# the key of each write, in the order they ran, with a ! before one that stores a flag
writes() { sed -nE "s/.* $FLAGGED: .*/!/p; s/.* key=($KEY).*/\1 /p" "$TRACE" | tr -d '\n'; }

ktap_header
ktap_plan 3

mark_dmesg
run_script "$SCRIPT"
[ -c "/dev/$DEVICE" ] || fail "the script's device did not appear"
kprobe_place "$GROUP/$WRITTEN" "$WRITTEN key=\$arg3" && kprobe_place "$GROUP/$FLAGGED" "$FLAGGED" || \
	skip_script "runtime/registerobject: couldn't place a kprobe on $WRITTEN or $FLAGGED"

cat "/dev/$DEVICE" || fail "the device did not open and read"
written=$(writes)
[ -c "/dev/${DEVICE}_second" ] || fail "the read did not register a second device"
grep -qE "^($KEY) !($KEY) $KEY \2 \1 $" <<< "$written" || \
	fail "a registration inside an open and its close wrote: $written"
ktap_pass "a registration takes its handle's entry before it stores the callback"

name="netfilter.register takes its hook's entry and its handle's before it stores the callback"
if [ -e /sys/module/luanetfilter ]; then
	echo > "$TRACE"
	run_script --context=softirq "$NETFILTER"
	written=$(writes)
	grep -qE "!($KEY) !($KEY) $KEY \2 \1 " <<< "$written" || fail "a script that registers a hook wrote: $written"
	ktap_pass "$name"
else
	ktap_skip "$name: luanetfilter not loaded"
fi

lunatik stop "$SCRIPT" > /dev/null
lunatik stop "$NETFILTER" > /dev/null 2>&1
check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

