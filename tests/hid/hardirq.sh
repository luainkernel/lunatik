#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# The context of a hid driver's runtime decides whether it is handed a report its
# transport delivers in hardirq, as usbhid does behind a USB host controller whose
# hc_driver carries no HCD_BH, OHCI's, UHCI's or musb's. The interrupt may come on
# the CPU that holds a softirq runtime's lock, taken with IRQs on, where its handler
# would spin on that lock for good.
#
# No test host carries such a controller, so transport.c, built against the running
# kernel and loaded for each case, adds one device and hands it REPORTS reports from
# a hard irq_work, in hardirq context, or, threaded, on a task with bottom halves and
# IRQs off, as the thread a kernel booted with threadirqs runs that controller's
# handler in. hardirq.lua registers a driver only that device matches, whose raw_event
# answers -EPROTO, which hid_input_report returns, and whose callbacks count
# themselves on the device's table for remove to print. The device is added and its
# reports delivered by one insmod, and the script stops after it, so nothing holds the
# runtime's lock when a report comes: a build without the refusal fails the case
# instead of spinning.
#
# - a softirq runtime's driver gets no raw_event for a report in hardirq, and
#   hid_input_report returns -EDEADLK for it;
# - each drop warns, naming the driver and the runtime it needs, and the
#   warnings are rate limited: fewer than the reports;
# - a softirq runtime's driver gets a report delivered from the handler's thread,
#   with IRQs off as in hardirq and no lock of its CPU under it, so a refusal keyed
#   on IRQs rather than on hardirq fails the case;
# - a hardirq runtime's driver gets each report in hardirq, its probe,
#   report_fixup and remove, and its probe, which a task delivers, runs with IRQs
#   off, where a softirq runtime's runs with them on;
# - the body of a hardirq runtime stops a driver, through a to-be-closed variable.
#
# Skips where the kernel has no HID bus or no build tree.
#
# Usage: sudo bash tests/hid/hardirq.sh

SCRIPT="tests/hid/hardirq"
MODULE="transport"
REPORTS=30
EPROTO=-71   # what hardirq.lua's raw_event answers
EDEADLK=-35  # what luahid answers for a report it drops
OTHERS=3     # probe, report_fixup and remove
WARNING="luahid: lunatik_hid_hardirq: dropped a report delivered in hardirq, which needs a hardirq runtime"
CLOSED="/sys/bus/hid/drivers/lunatik_hid_closed"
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

# deliver <context> [threaded=1]: the reports, to the driver of a runtime of the context; leaves in $status what
# hid_input_report returned for the last, and in $closed whether the driver the body stopped left the bus
deliver() {
	run_script --context="$1" "$SCRIPT"
	[ -d "$CLOSED" ] && closed=no || closed=yes
	insmod "$TMP/$MODULE.ko" reports=$REPORTS $2 || fail "hid/hardirq: $MODULE.ko did not load"
	status=$(cat "/sys/module/$MODULE/parameters/status")
	rmmod "$MODULE"
	lunatik stop "$SCRIPT"
}

# counted <callbacks> <on|off>: remove printed how many callbacks the device got, and probe's IRQs
counted() { dmesg_since | grep -qF "hid/hardirq: $1 callbacks, probe with IRQs $2"; }

ktap_header
ktap_plan 6

[ -d /sys/bus/hid ] || skip_script "hid/hardirq: the kernel has no HID bus"
[ -f "$BUILD/Makefile" ] || skip_script "hid/hardirq: no build tree at $BUILD"

TMP=$(mktemp -d)
build_module "$DIR/$MODULE.c" "$TMP" || fail "hid/hardirq: $MODULE.c did not build"

mark_dmesg
deliver softirq
warned=$(dmesg_since | grep -cF "$WARNING")
[ "$status" = "$EDEADLK" ] && counted $OTHERS on ||
	fail "a softirq runtime's driver got a report in hardirq, or hid_input_report returned $status, not $EDEADLK"
ktap_pass "a softirq runtime's driver gets no raw_event for a report delivered in hardirq"

[ "$warned" -ge 1 ] && [ "$warned" -lt "$REPORTS" ] || fail "$REPORTS reports dropped in hardirq warned $warned times"
ktap_pass "a report dropped in hardirq warns, naming the driver and the runtime it needs, fewer times than reports drop"

deliver softirq threaded=1
[ "$status" = "$EPROTO" ] && counted $((OTHERS + REPORTS)) on ||
	fail "a softirq runtime's driver missed an interrupt thread's reports: hid_input_report returned $status"
ktap_pass "a softirq runtime's driver gets a report an interrupt thread delivers with IRQs off"

deliver hardirq
[ "$status" = "$EPROTO" ] && counted $((OTHERS + REPORTS)) off ||
	fail "a hardirq runtime's driver missed a report in hardirq, or its probe ran with IRQs on: hid_input_report returned $status"
ktap_pass "a hardirq runtime's driver gets a report delivered in hardirq, and its probe runs with IRQs off"

[ "$closed" = yes ] || fail "a driver a hardirq runtime's body stopped is still on the hid bus"
ktap_pass "a hardirq runtime's body stops a driver"

check_dmesg && ktap_pass "hid/hardirq: no Lua errors, kernel warnings or oopses"

ktap_totals

