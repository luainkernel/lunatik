#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# A device.new the kernel refuses after the driver's table is in the Lua registry
# keeps nothing.
#
# duplicate.lua creates lunatik_duplicate and asks for a second device under the
# same name, which device_create refuses with EEXIST, the kernel logging the
# duplicate with a call trace. duplicate_uncollected.lua does the same with its
# collector stopped. The test checks that:
#
# - the second device.new of duplicate.lua raised EEXIST, and its driver table,
#   which the script holds only weakly, was collected;
# - /proc/devices, where alloc_chrdev_region lists a region by the device's
#   name, lists one region under it while duplicate_uncollected.lua runs, the
#   live device's: the refused device gave its region back at the refusal.
#
# Usage: sudo bash tests/device/duplicate.sh

SCRIPT="tests/device/duplicate"
UNCOLLECTED="tests/device/duplicate_uncollected"
NAME="lunatik_duplicate"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup()
{
	lunatik stop "$SCRIPT" 2>/dev/null
	lunatik stop "$UNCOLLECTED" 2>/dev/null
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 3

run_test "$SCRIPT" || fail "a taken name was not refused with EEXIST, or the refused device kept its driver"
ktap_pass "a name another device holds is refused with EEXIST, and its driver is dropped"

lunatik stop "$SCRIPT" > /dev/null
run_script "$UNCOLLECTED"
regions=$(grep -c " $NAME\$" /proc/devices)
lunatik stop "$UNCOLLECTED" > /dev/null
[ "$regions" -eq 1 ] || fail "/proc/devices lists $regions regions under $NAME, not the live device's one"
ktap_pass "a refused device.new gives its region back at the refusal"

check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

