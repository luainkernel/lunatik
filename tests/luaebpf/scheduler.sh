#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ashwani Kumar Kamal <ashwanikamal.im421@gmail.com>
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests `lunatik run` on a compiled sched_ext scheduler, the struct_ops path the
# C schedulers of tests/scx do not reach: they register an object clang built,
# this one the object luaebpf wrote. The program file declares the minimal
# scheduler bpf.scx writes, a name and an init callback that returns 0.
#   - the scheduler compiles, and a run with no device registers it: the link
#     register pins sits under the script's root, sched_ext reports the scheduler
#     enabled, and, with no kernel script beside it, no runtime is registered;
#     the stop unregisters it, sched_ext reports it disabled again, and the root
#     is gone
#   - a run while another scheduler is enabled exits 1 where the kernel refuses the
#     registration, leaves no root, and the scheduler enabled before it stays so
#   - a run with --dev is refused, before anything is created, the way a program
#     that needs a device is refused a missing one (notarget.sh)
#
# What the compiler refuses in a scheduler's program file is luaebpf's tests/scheduler.sh.
#
# These skip on a kernel without sched_ext (its kset is /sys/kernel/sched_ext),
# where the compiler's read of the kernel's `sched_ext_ops` has nothing to read
# so no scheduler program file compiles, while another sched_ext scheduler is
# enabled, and where the CLI's loader names a libbpf older than the struct_ops link.
#
# Usage: sudo bash tests/luaebpf/scheduler.sh

DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"
source "$DIR/common.sh"

LUAEBPF_RUNS="scheduler second"
SCHED=/sys/kernel/sched_ext
# the struct_ops map takes the scheduler's name, and the link register pins is named for it
LINK=luaebpfmin-link
NOLINK="sched_ext needs libbpf 1.2.0" # lualoader_open, luaebpf/loader.c
trap cleanup EXIT

luaebpf_start 3

[ -d "$SCHED" ] || skip_script "luaebpf: the kernel has no sched_ext"

[ "$(cat "$SCHED/state")" = disabled ] || skip_script "luaebpf: another sched_ext scheduler is enabled"

luaebpf_device || fail "luaebpf: the case could not create $LUAEBPF_DEV"
output=$(luaebpf_stage scheduler) || { comment "$output"; fail "luaebpf: scheduler.bpf.lua did not compile"; }
cp "$LUAEBPF_OBJECTS/scheduler.bpf.o" "$LUAEBPF_OBJECTS/second.bpf.o"

# the register path: no device, a link pinned, the scheduler enabled, and no runtime
output=$(lunatik run tests/luaebpf/scheduler 2>&1)
status=$?
grep -qF "$NOLINK" <<< "$output" && skip_script "luaebpf: $NOLINK"
luaebpf_undone "a scheduler refused while another is enabled leaves nothing" \
	second 1 "couldn't register luaebpfmin"
state=$(cat "$SCHED/state" 2>/dev/null)
pinned=$(ls "$LUAEBPF_ROOT/scheduler" 2>/dev/null | tr '\n' ' ')
listed=$(lunatik list)
stopped=$(lunatik stop tests/luaebpf/scheduler 2>&1)
halted=$?
# read at once: a pin removed with no detach unregisters the scheduler after the stop has returned
after=$(cat "$SCHED/state" 2>/dev/null)
left=$(ls -d "$LUAEBPF_ROOT/scheduler" 2>/dev/null)

[ "$status" -eq 0 ] && [ -z "$output" ] || { comment "$output"; fail "luaebpf: the run of scheduler exited $status"; }
[ "$pinned" = "luaebpfmin $LINK " ] || fail "luaebpf: the scheduler root holds '$pinned'"
[ "$state" = enabled ] || { comment "$(dmesg_since | grep -F sched_ext | tail -5)"; fail "luaebpf: sched_ext reports '$state', not enabled"; }
grep -qxF tests/luaebpf/scheduler <<< "$listed" && fail "luaebpf: a scheduler with no kernel script registered a runtime"
[ "$halted" -eq 0 ] && [ -z "$left" ] || { comment "$stopped"; fail "luaebpf: the stop exited $halted, leaving '$left'"; }
[ "$after" = disabled ] || fail "luaebpf: the stop left sched_ext '$after', not disabled"
ktap_pass "luaebpf: a scheduler compiles and registers with no device, and the stop unregisters it"

luaebpf_undone "a scheduler with --dev is refused" \
	scheduler 2 'is a scheduler and takes no device' --dev="$LUAEBPF_DEV"

check_dmesg
ktap_totals
[ $KTAP_FAIL -eq 0 ]

