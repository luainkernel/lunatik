#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# An open's file is in the registry before the open callback runs, so an insert
# that fails for lack of memory fails with nothing for a release to undo.
#
# order.lua creates lunatik_order, whose open calls linux.time. Kprobes on
# lualinux_time and on lunatik_lua_rawsetp, the core's symbol for the
# lua_rawsetp that writes the registry, are read in the order they ran as a cat
# opens the device, reads its end of file and closes it:
#
# - the file is written before the callback, nothing is written between the
#   callback and the release, and the release drops the file with one write.
#
# The order is read and no allocation is failed. Skips where one of the two
# functions cannot be probed.
#
# Usage: sudo bash tests/device/order.sh

SCRIPT="tests/device/order"
DEVICE="lunatik_order"
GROUP="lunatik_device_order"
WRITTEN="lunatik_lua_rawsetp"
CALLED="lualinux_time"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" 2>/dev/null
	kprobe_remove "$GROUP/$WRITTEN"
	kprobe_remove "$GROUP/$CALLED"
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 2

mark_dmesg
run_script "$SCRIPT"
[ -c "/dev/$DEVICE" ] || fail "the script's device did not appear"
for symbol in "$WRITTEN" "$CALLED"; do
	kprobe_place "$GROUP/$symbol" "$symbol" || skip_script "device/order: couldn't place a kprobe on $symbol"
done

cat "/dev/$DEVICE" || fail "the device did not open and read"
order=$(kprobe_order "$GROUP")
[ "$order" = "$WRITTEN $CALLED $WRITTEN" ] || fail "an open and its release ran: $order"
ktap_pass "an open's file is registered before its callback runs, and its release drops it"

lunatik stop "$SCRIPT" > /dev/null
check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

