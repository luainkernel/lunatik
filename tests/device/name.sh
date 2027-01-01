#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# device.new uses the driver's name as given, never as a format, and refuses a
# name that is empty as a C string, which the kernel's kobject_add_internal
# refuses with a WARN once device_create reaches it, and one that holds a NUL
# further in, which the kernel would cut there. It refuses a name of more than
# NAME_MAX bytes too: the kernel would register its device, and devtmpfs would
# make no node for it.
#
# name.lua asks for a device named "", for one named "\0x", whose Lua length
# is 2 but which reaches the kernel as "", for one named
# "lunatik_name_refused\0x" and for one of NAME_MAX + 1 'y', with its collector
# stopped, so a region a refused name took stays registered until the runtime
# stops. It then creates two devices, one named 'x' NAME_MAX times and the other
# lunatik%%device, whose '%%' a format turns into one '%' without reading an
# argument, so a build that formats the name lists lunatik%device and fails the
# case rather than crash:
#
# - each empty name raises "bad field 'name' (empty)", the one with a NUL
#   further in "bad field 'name' (contains zeros)", and the one past NAME_MAX
#   "'name' is too long";
# - a refused name registers nothing: /proc/devices, where alloc_chrdev_region
#   lists a region by the device's name, lists no major with an empty name, with
#   lunatik_name_refused or with the 'y' of the long one, and /dev has no node
#   by lunatik_name_refused;
# - /sys/class/luadevice/ lists lunatik%%device under that name, byte for byte;
# - devtmpfs creates the node /dev/lunatik%%device, and that of the device whose
#   name has NAME_MAX bytes.
#
# No case names a device with a directive that takes an argument, which such a
# build reads from no argument.
#
# Usage: sudo bash tests/device/name.sh

SCRIPT="tests/device/name"
NAME="lunatik%%device"
REFUSED="lunatik_name_refused"
LONGEST=$(printf 'x%.0s' $(seq 1 255)) # NAME_MAX

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() { lunatik stop "$SCRIPT" 2>/dev/null; }
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 6

mark_dmesg
run_script "$SCRIPT"
ktap_pass "an empty name, one that holds a NUL and one past NAME_MAX are refused, naming the field"

grep -qE '^ *[0-9]+ $' /proc/devices && fail "a refused name left a region registered with an empty name"
[ -e "/dev/$REFUSED" ] && fail "a refused name left a node under /dev/$REFUSED"
grep -qw "$REFUSED" /proc/devices && fail "a refused name left a region registered under $REFUSED"
grep -q " yyyyyyyy" /proc/devices && fail "a name past NAME_MAX left a region registered"
ktap_pass "a refused name registers nothing"

[ -e "/sys/class/luadevice/$NAME" ] ||
	fail "/sys/class/luadevice/ lists '$(ls /sys/class/luadevice/ | tr '\n' ' ')', not $NAME"
ktap_pass "sysfs lists the device under its name as given"

[ -c "/dev/$NAME" ] || fail "no character node /dev/$NAME"
ktap_pass "the node takes the device's name as given"

[ -c "/dev/$LONGEST" ] || fail "no character node for a name of NAME_MAX bytes"
ktap_pass "a name of NAME_MAX bytes gets its node"

lunatik stop "$SCRIPT" > /dev/null
check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

