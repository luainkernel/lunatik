#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# An open that waits for the runtime's lock behind the lunatik stop that closes
# the runtime fails with ENXIO and gives back its share of the device.
#
# closing.lua creates lunatik_closing and lunatik_closing_sleep, whose read
# sleeps in linux.schedule under the runtime's lock. The order is forced:
# lunatik stop runs once /proc shows the reader asleep there, lunatik_closing is
# opened once /proc shows the stop asleep in lunatik_closekillable, and the
# reader gets the signal that ends its sleep once /proc shows the open asleep in
# luadevice_fop_open. The mutex queues its waiters in order and an unlock wakes
# the first alone, so the stop closes the runtime before the open takes the lock:
#
# - the open fails with ENXIO and never reaches luadevice_callopen, which a
#   kprobe counts: an open that took the lock ahead of the stop reaches it, and
#   fails the case with a message of its own;
# - a kprobe on luadevice_free counts the memory of lunatik_closing going once
#   the open and the stop have returned; the shell's file holds the other device.
#
# Skips where one of the two functions cannot be probed.
#
# Usage: sudo bash tests/device/closing.sh

SCRIPT="tests/device/closing"
CLOSING="lunatik_closing"
SLEEPER="lunatik_closing_sleep"
GROUP="lunatik_device_closing"
LOOKED="luadevice_callopen"
FREED="luadevice_free"
ENXIO="No such device or address"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

export LC_ALL=C

cleanup() {
	exec 3<&- 4<&-
	lunatik stop "$SCRIPT" 2>/dev/null
	kprobe_remove "$GROUP/$LOOKED"
	kprobe_remove "$GROUP/$FREED"
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 3

mark_dmesg
run_script "$SCRIPT"
[ -c "/dev/$CLOSING" ] && [ -c "/dev/$SLEEPER" ] || fail "the script's devices did not appear"
exec 3< "/dev/$SLEEPER"
for symbol in "$LOOKED" "$FREED"; do
	kprobe_place "$GROUP/$symbol" "$symbol" || skip_script "device/closing: couldn't place a kprobe on $symbol"
done

cat <&3 > /dev/null &
reader=$!
awaited asleep "$reader" lualinux_schedule || fail "the reader does not sleep under the runtime's lock"
lunatik stop "$SCRIPT" > /dev/null &
stopper=$!
awaited asleep "$stopper" lunatik_closekillable || fail "lunatik stop does not wait for the runtime's lock"
looked=$(kprobe_hits "$GROUP/$LOOKED") # lunatik stop has opened /dev/lunatik, a luadevice too, and opens it no more
exec 4< <({ : < "/dev/$CLOSING"; } 2>&1) # opens and reads nothing: a read past the stop fails with ENXIO too
awaited asleep $! luadevice_fop_open || fail "the open does not wait for the runtime's lock"
kill "$reader"
error=$(cat <&4)
wait "$reader" "$stopper" 2>/dev/null
looked=$(($(kprobe_hits "$GROUP/$LOOKED") - looked))
freed=$(kprobe_hits "$GROUP/$FREED")
exec 3<&- 4<&-

[ "$looked" -eq 0 ] || fail "the open took the lock ahead of lunatik stop"
[[ "$error" == *"$ENXIO"* ]] || fail "an open whose runtime closed while it waited did not fail with ENXIO: '$error'"
ktap_pass "an open that waits for the lock behind lunatik stop fails with ENXIO"

[ "$freed" -eq 1 ] || fail "the memory of $freed devices went, not of the refused open's alone"
ktap_pass "an open refused by its runtime's stop gives back its share of the device"

check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

