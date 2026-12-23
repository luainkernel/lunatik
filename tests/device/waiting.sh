#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# An open that waits for the runtime's lock while a callback stops its device
# fails with ENXIO, and its file leaves the registry.
#
# waiting.lua creates lunatik_waiting and lunatik_waiting_stop, whose read
# sleeps in linux.schedule under the runtime's lock and then stops the first.
# The order is forced: lunatik_waiting is opened once /proc shows the reader
# asleep in linux.schedule, and the reader gets the signal that ends its sleep
# once /proc shows the open asleep in luadevice_fop_open, which has taken its
# share of the device by then. Kprobes on luadevice_callopen, which looks the
# driver up under the lock, and on lunatik_lua_rawsetp, the core's symbol for
# the lua_rawsetp that writes the registry, are read in the order they ran:
#
# - the open fails with ENXIO from luadevice_callopen: one that finds the device
#   already stopped fails with the same errno and never reaches it;
# - the file is written before luadevice_callopen and dropped after it.
#
# Skips where one of the two functions cannot be probed.
#
# Usage: sudo bash tests/device/waiting.sh

SCRIPT="tests/device/waiting"
WAITING="lunatik_waiting"
STOPPER="lunatik_waiting_stop"
GROUP="lunatik_device_waiting"
WRITTEN="lunatik_lua_rawsetp"
LOOKED="luadevice_callopen"
ENXIO="No such device or address"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

export LC_ALL=C

cleanup() {
	exec 3<&- 4<&-
	lunatik stop "$SCRIPT" 2>/dev/null
	kprobe_remove "$GROUP/$WRITTEN"
	kprobe_remove "$GROUP/$LOOKED"
}
trap cleanup EXIT
cleanup

# wchan is 0 for a task preempted in the function; read before the stack, it may name an earlier sleep
asleep() { grep -qsF " $2+" "/proc/$1/stack" && [ "$(cat "/proc/$1/wchan")" != 0 ]; }

ktap_header
ktap_plan 3

mark_dmesg
run_script "$SCRIPT"
[ -c "/dev/$WAITING" ] && [ -c "/dev/$STOPPER" ] || fail "the script's devices did not appear"
exec 3< "/dev/$STOPPER" # held past the reader, whose release would write the registry too
for symbol in "$WRITTEN" "$LOOKED"; do
	kprobe_place "$GROUP/$symbol" "$symbol" || skip_script "device/waiting: couldn't place a kprobe on $symbol"
done

cat <&3 > /dev/null &
reader=$!
awaited asleep "$reader" lualinux_schedule || fail "the reader does not sleep under the runtime's lock"
exec 4< <({ : < "/dev/$WAITING"; } 2>&1) # opens and reads nothing: a read of a stopped device fails with ENXIO too
awaited asleep $! luadevice_fop_open || fail "the open does not wait for the runtime's lock"
kill "$reader"
error=$(cat <&4)
order=$(kprobe_order "$GROUP")
wait "$reader" 2>/dev/null
exec 3<&- 4<&-
lunatik stop "$SCRIPT" > /dev/null

[[ "$error" == *"$ENXIO"* ]] || fail "an open whose device stopped while it waited did not fail with ENXIO: '$error'"
[[ "$order" == *"$LOOKED"* ]] || fail "the open did not wait for the lock, and was refused before it: $order"
ktap_pass "an open that waits for the lock while its device is stopped fails with ENXIO"

[[ "$order" == *"$WRITTEN $LOOKED $WRITTEN" ]] || fail "the refused open left its file in the registry: $order"
ktap_pass "an open refused after its wait drops its file from the registry"

check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

