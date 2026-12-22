#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# The release of a refused hid driver, deferred to a kernel worker, leaves its
# runtime's Lua state alone.
#
# refused_driver.lua, a softirq runtime, registers a driver and then two more
# under the same name, each of which the kernel refuses with EBUSY once
# hid.register has attached the driver's data object. The script collects the
# first in its body: that release runs on the body's own task, which may write
# the state, so it detaches the data object, and a kprobe on luadata_release
# reads it freed at the next collection, before the runtime is armed. The script
# catches the second raise with its collector stopped, so that driver outlives
# the body. refused.lua resumes the runtime, which runs a full collection under
# its lock, with bottom halves off: the driver's last reference drops there, and
# a probe on the return of luahid_release reads that its release ran on a
# kworker. No device matches any of the drivers, so nothing else runs in that
# runtime.
#
# That release holds no lock of the runtime, so it must not remove the data
# object from the registry. A second collection, once the release has returned,
# would free an object it removed, on a kworker too: the runtime is then stopped,
# and the kprobe on luadata_release must read two more data objects freed, that
# driver's and the registered one's, both by the task that closed the runtime.
#
# A build without the fix writes the Lua state from the worker while the
# collection may still run in it, so the test skips unless the loaded luahid is
# the installed one and that file calls lunatik_ownsstate.
#
# Usage: sudo bash tests/hid/refused.sh

DRIVER="tests/hid/refused_driver"
COLLECT="tests/hid/refused"
MODULE="luahid"
FIX="lunatik_ownsstate"
RELEASED="lunatik_hid/luahid_release"
FREED="lunatik_hid/luadata_release"
OBJECTS=3 # a data object per hid.register, the refused ones' included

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
deferred() { grep -c " ${1#*/}: .*comm=\"kworker/" "$TRACING/instances/${1%%/*}/trace"; }

collect()
{
	run_script "$COLLECT"
	lunatik stop "$COLLECT" > /dev/null 2>&1
}

[ -e /sys/module/$MODULE ] || skip_script "hid/refused: $MODULE not loaded"
carries $MODULE $FIX || skip_script "hid/refused: the loaded $MODULE would write a Lua state from a kernel worker"
kprobe_place "$RELEASED" 'luahid_release comm=$comm' r || skip_script "hid/refused: couldn't probe luahid_release"
kprobe_place "$FREED" 'luadata_release comm=$comm' || skip_script "hid/refused: couldn't probe luadata_release"

ktap_header
ktap_plan 4

mark_dmesg
run_script --context=softirq "$DRIVER"
released=$(kprobe_hits "$RELEASED")
[ "$released" -eq 1 ] || fail "$released drivers released before the runtime was armed, not the one its body collects"
[ "$(kprobe_hits "$FREED")" -eq 1 ] || fail "the data object of a driver released in the script's body was not freed there"
ktap_pass "a refused driver collected in its script's body has its data object freed there"

collect
awaited reached "$RELEASED" 2
[ "$(deferred "$RELEASED")" -eq 1 ] || fail "the refused driver was not released on a kworker"
ktap_pass "a refused driver collected under its runtime's lock is released on a kworker"

collect
lunatik stop "$DRIVER" > /dev/null 2>&1
awaited reached "$FREED" $OBJECTS
freed=$(kprobe_hits "$FREED")
early=$(deferred "$FREED")
[ "$freed" -eq $OBJECTS ] || fail "$freed data objects freed once the runtime closed, not $OBJECTS"
[ "$early" -eq 0 ] || fail "$early of the $OBJECTS data objects freed on a kworker, before the runtime closed"
ktap_pass "a refused driver's data object stays in the registry until its runtime closes"

check_dmesg && ktap_pass "hid/refused: no Lua errors, kernel warnings or oopses"

ktap_totals

