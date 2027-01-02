#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# A hid driver the kernel refuses is released at the refusal, so that its runtime
# can close without waiting for a collection.
#
# refused_driver.lua, a softirq runtime, stops its collector, registers a driver
# and then another under the same name, which the kernel refuses with EBUSY once
# hid.register has attached the driver's data object. A kprobe on luahid_release
# reads the refused driver released when the script returns. refused.lua then
# resumes the runtime, which runs a full collection, and a kprobe on
# luadata_release reads the refused driver's data object freed while the runtime
# runs. No device matches either driver, so nothing else runs in that runtime.
#
# Usage: sudo bash tests/hid/refused.sh

DRIVER="tests/hid/refused_driver"
COLLECT="tests/hid/refused"
MODULE="luahid"
RELEASED="lunatik_hid/luahid_release"
FREED="lunatik_hid/luadata_release"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup()
{
	lunatik stop "$COLLECT" > /dev/null 2>&1
	lunatik stop "$DRIVER" > /dev/null 2>&1
	kprobe_remove "$RELEASED"
	kprobe_remove "$FREED"
}
trap cleanup EXIT
cleanup

reached() { [ "$(kprobe_hits "$1")" -ge "$2" ]; }

[ -e /sys/module/$MODULE ] || skip_script "hid/refused: $MODULE not loaded"
kprobe_place "$RELEASED" luahid_release || skip_script "hid/refused: couldn't probe luahid_release"
kprobe_place "$FREED" luadata_release || skip_script "hid/refused: couldn't probe luadata_release"

ktap_header
ktap_plan 3

mark_dmesg
run_script --context=softirq "$DRIVER"
released=$(kprobe_hits "$RELEASED")
[ "$released" -eq 1 ] || fail "$released drivers released when the script returned, not the refused one"
ktap_pass "a refused driver is released at the refusal"

run_script "$COLLECT"
awaited reached "$FREED" 1
freed=$(kprobe_hits "$FREED")
[ "$freed" -eq 1 ] || fail "$freed data objects freed while the runtime runs, not the refused driver's"
ktap_pass "a refused driver's data object is freed while its runtime runs"

check_dmesg && ktap_pass "hid/refused: no Lua errors, kernel warnings or oopses"

ktap_totals

