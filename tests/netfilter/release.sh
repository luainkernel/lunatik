#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Releasing a netfilter hook, by the stop of its runtime or of its percpu set, or
# by the unwinding of a script that raises after it registered one, returns only
# once every callback in progress has: such a callback reads the hook, which the
# release frees.
#
# release.lua holds a callback in progress, on a hook of a runtime of its own,
# for 200 ms a packet, with marked pings from the last CPU, and releases, from CPU
# 0 and as that callback takes a packet, a hook that no packet reaches, ARP's
# FORWARD, which only br_netfilter calls: each of the four releases must find, as
# it returns, that the callback has left the packet it was in. The hook released
# is one no callback reads, so a build whose release does not wait for it fails
# the case and reads no freed memory.
#
# release_race.lua then creates and stops a LOCAL_OUT hook in a loop, two seconds
# as a runtime and two as a percpu set, under pings from every online CPU, its
# callback staying 500 us with each packet and returning a mark under a mask. A
# runtime of its own follows each ping by its ICMP identifier and sequence number
# from a hook before that one to a hook after it: each must get through, since the
# callback and the policy both accept, and leave with the mark it was sent with or
# with the callback's bits under the mask, and at least one must carry the latter.
# The race is not forced, and what it would read of a freed hook shows for certain
# only on a kernel with KASAN, whose report check_dmesg reads.
#
# Without the wait the second half reads freed memory, so the test skips unless
# the loaded module is the installed one and that file calls synchronize_net. It
# needs two CPUs, one to hold the callback and one to release.
#
# Usage: sudo bash tests/netfilter/release.sh

RELEASE="tests/netfilter/release"
RACE="tests/netfilter/release_race"
MODULE="luanetfilter"
WAIT="synchronize_net"
TARGET="127.0.0.232"
HOLD=231
MARK=232
LAST=$(sed 's/.*[-,]//' /sys/devices/system/cpu/online)
PINGS=()

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

unping() {
	[ ${#PINGS[@]} -eq 0 ] && return
	kill "${PINGS[@]}" 2>/dev/null
	wait "${PINGS[@]}" 2>/dev/null
	PINGS=()
}

cleanup() {
	unping
	lunatik stop "$RELEASE" 2>/dev/null
	lunatik stop "$RACE" 2>/dev/null
}
trap cleanup EXIT
cleanup

pinned() { taskset -c 0 lunatik "$@"; }

# pings <cpu> <mark> <interval>: marked pings from that CPU until unping, bounded in case nothing ends them
pings() {
	taskset -c "$1" ping -q -w 60 -i "$3" -m "$2" $TARGET > /dev/null 2>&1 &
	PINGS+=($!)
}

# reports <title>...: each case the script reported
reports() {
	local title
	for title; do
		if passed "$title"; then ktap_pass "$title"; else ktap_fail "$title"; fi
	done
}

[ -e /sys/module/$MODULE ] || skip_script "netfilter/release: $MODULE not loaded"
carries $MODULE $WAIT || skip_script "netfilter/release: the loaded $MODULE does not wait for a callback in progress"
lacks CONFIG_NETFILTER_FAMILY_ARP && skip_script "netfilter/release: needs CONFIG_NETFILTER_FAMILY_ARP"
command -v taskset > /dev/null 2>&1 || skip_script "netfilter/release: taskset not available"
[ "$LAST" -gt 0 ] || skip_script "netfilter/release: needs two CPUs"

ktap_header
ktap_plan 7

mark_dmesg
pings "$LAST" $HOLD 0.3
CLI=pinned run_script "$RELEASE"
unping
reports "a runtime's stop returns once the callback in progress has" \
	"a percpu set's stop returns once the callback in progress has" \
	"a script that raises is undone once the callback in progress has returned" \
	"a percpu script that raises is undone once the callback in progress has returned"

for cpu in $(seq 0 "$LAST"); do
	pings "$cpu" $MARK 0.005 # taskset fails for one that is offline, which sends none
done
run_script "$RACE"
unping
reports "a runtime stopped under traffic leaves each packet its mark or the one its callback set" \
	"a percpu set stopped under traffic leaves each packet its mark or the one its callback set"

check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

