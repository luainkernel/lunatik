#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# A registration that raises as it stores its handle keeps no callback and closes
# the handle at the raise, since the script never got one to stop.
#
# A registration stores the callback and then its handle in one protected call,
# and on any error of that call takes the callback out and closes the handle. No
# case makes the store run out of memory: the raise comes from the protected call
# itself, "C stack overflow" near the bound on nested C calls, before either store.
#
# - registerobject.lua, on the read of its device, recurses through pcall and at
#   each level calls fsnotify.watch, stopping the watch it gets. It does so from
#   eight starting depths, so that at some level the call starts under the bound
#   and its protected call crosses it. It answers how many callbacks of the calls
#   that raised a full collection leaves, which has to be none. Kprobes on
#   lunatik_lua_rawsetp and lunatik_lua_pcallk, the core's symbols for the
#   lua_rawsetp that writes the registry and for lua_pcall, show a raise closing
#   its watch: the watch's event is written, the protected call is made, and the
#   next writes clear the key the callback goes under and then the event's, which
#   the release of the watch drops.
# - percpu_netfilter.lua, run as a plain runtime, registers a hook, whose handle
#   is stored under the hook: a protected call is made, then the two keys are
#   written, and nf_register_net_hook comes next. The order is read and nothing
#   raises. Skips without luanetfilter.
#
# Skips without luafsnotify, or where one of the functions cannot be probed.
#
# Usage: sudo bash tests/runtime/registerobject.sh

SCRIPT="tests/runtime/registerobject"
NETFILTER="tests/runtime/percpu_netfilter"
DEVICE="/dev/lunatik_registerobject"
GROUP="lunatik_registerobject"
WRITTEN="lunatik_lua_rawsetp"
PROTECTED="lunatik_lua_pcallk"
HOOKED="nf_register_net_hook"
KEY="0x[0-9a-f]+"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

TRACE="$TRACING/instances/$GROUP/trace"

cleanup() {
	lunatik stop "$SCRIPT" > /dev/null 2>&1
	lunatik stop "$NETFILTER" > /dev/null 2>&1
	kprobe_remove "$GROUP/$WRITTEN"
	kprobe_remove "$GROUP/$PROTECTED"
	kprobe_remove "$GROUP/$HOOKED"
}
trap cleanup EXIT
cleanup

# in the order they ran, the key of each write, a ! for a protected call and a | for a hook's registration
calls() { sed -nE "s/.* $PROTECTED: .*/!/p; s/.* $HOOKED: .*/|/p; s/.* key=($KEY).*/\1 /p" "$TRACE" | tr -d '\n'; }

ktap_header
ktap_plan 3

[ -e /sys/module/luafsnotify ] || skip_script "runtime/registerobject: luafsnotify not loaded"

mark_dmesg
run_script "$SCRIPT"
[ -c "$DEVICE" ] || fail "the script's device did not appear"
kprobe_place "$GROUP/$WRITTEN" "$WRITTEN key=\$arg3" && kprobe_place "$GROUP/$PROTECTED" "$PROTECTED" || \
	skip_script "runtime/registerobject: couldn't place a kprobe on $WRITTEN or $PROTECTED"

kept=$(cat "$DEVICE") || fail "the device did not open and read"
ran=$(calls)
lunatik stop "$SCRIPT" > /dev/null
[ "$kept" = 0 ] || fail "the registry keeps $kept callbacks of registrations that raised"
grep -qE "($KEY) !$KEY \1 " <<< "$ran" || fail "no registration that raised closed its handle there"
ktap_pass "a registration that raises keeps no callback and closes its handle"

name="netfilter.register stores its handle in a protected call"
if [ ! -e /sys/module/luanetfilter ]; then
	ktap_skip "$name: luanetfilter not loaded"
elif ! kprobe_place "$GROUP/$HOOKED" "$HOOKED"; then
	ktap_skip "$name: couldn't place a kprobe on $HOOKED"
else
	echo > "$TRACE"
	run_script --context=softirq "$NETFILTER"
	ran=$(calls)
	lunatik stop "$NETFILTER" > /dev/null
	grep -qE "!$KEY $KEY \|" <<< "$ran" || fail "a script that registers a hook ran: $ran"
	ktap_pass "$name"
fi

check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

