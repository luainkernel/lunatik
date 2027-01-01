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
# duplicate with a call trace. The script then runs a garbage collection, and the
# test checks that:
#
# - the second device.new raised EEXIST, and its driver table, which the script
#   holds only weakly, was collected;
# - /proc/devices, where alloc_chrdev_region lists a region by the device's
#   name, lists one region under it, the live device's: the refused device was
#   collected and gave its region back.
#
# Usage: sudo bash tests/device/duplicate.sh

SCRIPT="tests/device/duplicate"
NAME="lunatik_duplicate"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() { lunatik stop "$SCRIPT" 2>/dev/null; }
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 3

run_test "$SCRIPT" || fail "a taken name was not refused with EEXIST, or the refused device kept its driver"
ktap_pass "a name another device holds is refused with EEXIST, and its driver is dropped"

regions=$(grep -c " $NAME\$" /proc/devices)
[ "$regions" -eq 1 ] || fail "/proc/devices lists $regions regions under $NAME, not the live device's one"
ktap_pass "a refused device.new keeps no region"

lunatik stop "$SCRIPT" > /dev/null
check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

