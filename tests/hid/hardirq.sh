#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# A report delivered in hardirq is dropped before it reaches a hid driver, whose
# softirq runtime takes its lock with IRQs on: an interrupt on the CPU that holds
# the lock would spin on it for good. usbhid delivers there behind a USB host
# controller whose hc_driver carries no HCD_BH, OHCI's, UHCI's or musb's.
#
# No test host carries such a controller, so transport.c, built against the running
# kernel and loaded once a delivery, adds one device and hands it REPORTS reports from
# a hard irq_work, in hardirq context, or, with threaded=1, on a task with bottom
# halves and IRQs off, as the thread that runs that controller's handler on a kernel
# booted with threadirqs. hardirq.lua registers a driver only that device matches,
# whose raw_event counts the report and answers -EPROTO, which hid_input_report
# returns, and whose remove prints the count. The insmod that adds the device
# delivers its reports, after the probe and before the remove, so nothing holds the
# runtime's lock when one comes: no case provokes the hang.
#
# - raw_event runs for no report delivered in hardirq, and hid_input_report returns
#   the -EDEADLK luahid drops it with;
# - the drop warns, naming the driver, and the warnings are rate limited: fewer than
#   the reports;
# - raw_event runs for each report the thread delivers, with IRQs off as in hardirq,
#   so a drop keyed on IRQs rather than on hardirq fails the case.
#
# Skips where the kernel has no HID bus or no build tree.
#
# Usage: sudo bash tests/hid/hardirq.sh

SCRIPT="tests/hid/hardirq"
MODULE="transport"
REPORTS=30   # past the burst the kernel's default rate limit lets through
EPROTO=-71   # what hardirq.lua's raw_event answers
EDEADLK=-35  # what luahid answers for a report it drops
WARNING="luahid: lunatik_hid_hardirq: dropped a report delivered in hardirq"
DIR="$(dirname "$(readlink -f "$0")")"
TMP=""

source "$DIR/../lib.sh"

cleanup() {
	grep -q "^$MODULE " /proc/modules && rmmod "$MODULE"
	lunatik stop "$SCRIPT" > /dev/null 2>&1
	[ -z "$TMP" ] || rm -rf "$TMP"
}
trap cleanup EXIT
cleanup

# deliver [threaded=1]: hands the driver the reports, and leaves in $status what hid_input_report returned
# for the last report and in $ran the count of runs of raw_event, which remove prints
deliver() {
	mark_dmesg
	run_script --context=softirq "$SCRIPT"
	insmod "$TMP/$MODULE.ko" reports=$REPORTS $1 || fail "hid/hardirq: $MODULE.ko did not load"
	status=$(cat "/sys/module/$MODULE/parameters/status")
	rmmod "$MODULE"
	lunatik stop "$SCRIPT"
	ran=$(dmesg_since | sed -n 's/.*hid\/hardirq: raw_event ran \([0-9]*\) times.*/\1/p')
}

# delivered <case> <ran> <status>: passes the case when raw_event ran and hid_input_report returned as given
delivered() {
	if [ "$ran" = "$2" ] && [ "$status" = "$3" ]; then
		ktap_pass "$1"
	else
		ktap_fail "$1: raw_event ran ${ran:-an unknown number of} times, and hid_input_report returned $status"
	fi
}

ktap_header
ktap_plan 5

[ -d /sys/bus/hid ] || skip_script "hid/hardirq: the kernel has no HID bus"
[ -f "$BUILD/Makefile" ] || skip_script "hid/hardirq: no build tree at $BUILD"

TMP=$(mktemp -d)
build_module "$DIR/$MODULE.c" "$TMP" || fail "hid/hardirq: $MODULE.c did not build"

deliver
delivered "hid/hardirq: a report delivered in hardirq is dropped and raw_event does not run" 0 $EDEADLK

name="hid/hardirq: the drop warns, naming the driver, fewer times than reports drop"
warned=$(dmesg_since | grep -cF "$WARNING")
if [ "$warned" -ge 1 ] && [ "$warned" -lt "$REPORTS" ]; then
	ktap_pass "$name"
else
	ktap_fail "$name: $warned warnings for $REPORTS reports"
fi
check_dmesg && ktap_pass "hid/hardirq: no Lua errors, kernel warnings or oopses in hardirq"

deliver threaded=1
delivered "hid/hardirq: raw_event runs for a report an interrupt thread delivers with IRQs off" $REPORTS $EPROTO
check_dmesg && ktap_pass "hid/hardirq: no Lua errors, kernel warnings or oopses in the thread"

ktap_totals

