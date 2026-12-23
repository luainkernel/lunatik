#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# A device's table is in the registry before the probe callback runs, so an
# insert that fails for lack of memory fails with nothing for a remove to undo.
#
# order.lua registers lunatik_hid_order, whose probe calls linux.time, and the
# peer of device.sh, uhid.c, then creates the one device it matches and destroys
# it. Kprobes on lualinux_time and on lunatik_lua_rawsetp, the core's symbol for
# the lua_rawsetp that writes the registry, are read in the order they ran:
#
# - the table is written before the callback, nothing is written between the
#   callback and the remove, and the remove drops the table with one write.
#
# The order is read and no allocation is failed. Skips where one of the two
# functions cannot be probed, and where there is no /dev/uhid (CONFIG_UHID) or no
# gcc to build the peer.
#
# Usage: sudo bash tests/hid/order.sh

SCRIPT="tests/hid/order"
PRODUCT="0001"
GROUP="lunatik_hid_order"
WRITTEN="lunatik_lua_rawsetp"
CALLED="lualinux_time"
DIR="$(dirname "$(readlink -f "$0")")"
PEER_BIN="$(mktemp)"
OUT="$(mktemp)"
PEER=""

source "$DIR/../lib.sh"

# ends the peer, whose exit destroys its device
peer_stop() {
	[ -n "$PEER" ] && kill "$PEER" 2>/dev/null && wait "$PEER" 2>/dev/null
	PEER=""
}

cleanup() {
	peer_stop
	lunatik stop "$SCRIPT" 2>/dev/null
	kprobe_remove "$GROUP/$WRITTEN"
	kprobe_remove "$GROUP/$CALLED"
	rm -f "$PEER_BIN" "$OUT"
}
trap cleanup EXIT
cleanup

[ -c /dev/uhid ] || skip_script "hid/order: no /dev/uhid to create a device with (CONFIG_UHID)"
build_peer "$DIR/uhid.c" "$PEER_BIN" || skip_script "hid/order: no peer to create a device, without gcc or failing to build"

ready() { grep -qx ready "$OUT"; }

ktap_header
ktap_plan 2

mark_dmesg
run_script --context=softirq "$SCRIPT"
for symbol in "$WRITTEN" "$CALLED"; do
	kprobe_place "$GROUP/$symbol" "$symbol" || skip_script "hid/order: couldn't place a kprobe on $symbol"
done

"$PEER_BIN" "$PRODUCT" > "$OUT" 2>&1 &
PEER=$!
awaited ready || fail "the peer did not report: $(cat "$OUT")"
peer_stop
order=$(kprobe_order "$GROUP")
[ "$order" = "$WRITTEN $CALLED $WRITTEN" ] || fail "a probe and its remove ran: $order"
ktap_pass "a device's table is registered before its probe runs, and its remove drops it"

lunatik stop "$SCRIPT" > /dev/null
check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

