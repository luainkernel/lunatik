#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# rcu.synchronize returns only once every packet whose walk of the netfilter
# hooks began before it has left that walk.
#
# synchronize_hold.lua, a percpu set, registers a LOCAL_OUT hook whose callback
# reads a flag of lunatik._ENV as it starts, stays 10 ms with its packet and
# counts, as it ends, the packets whose flag it read set. Under pings from every
# online CPU, synchronize.lua, in a process runtime, sets the flag, waits until a
# callback of each of those CPUs has counted one and one that read the flag set
# is in progress, which the callback tells as it takes its packet, clears the
# flag, waits with rcu.synchronize, reads the counts and reads them again once
# any callback in progress has long ended: in none of 20 rounds may they have
# grown. The same rounds without the wait must see them grow, since each clears
# the flag under a callback that counts as it ends. Neither half frees what a
# callback reads.
#
# It needs two CPUs: a callback keeps its CPU, so the one that clears the flag
# finds one in progress only on another.
#
# Usage: sudo bash tests/netfilter/synchronize.sh

SCRIPT="tests/netfilter/synchronize"
MODULE="luanetfilter"
TARGET="127.0.0.233"
MARK=233
DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"
source "$DIR/common.sh"

cleanup() {
	unping
	lunatik stop "$SCRIPT" 2>/dev/null
}
trap cleanup EXIT
cleanup

[ -e /sys/module/$MODULE ] || skip_script "netfilter/synchronize: $MODULE not loaded"
command -v taskset > /dev/null 2>&1 || skip_script "netfilter/synchronize: taskset not available"
[ "$LAST" -gt 0 ] || skip_script "netfilter/synchronize: needs two CPUs"

ktap_header
ktap_plan 3

mark_dmesg
pings_everywhere $MARK 0.02
run_script "$SCRIPT"
unping
reports "no callback that read the flag set is in progress after rcu.synchronize" \
	"without the wait a callback that read the flag set is in progress"

check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

