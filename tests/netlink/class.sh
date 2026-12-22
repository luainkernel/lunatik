#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests netlink.rt.class() over two dummy devices in a network namespace of the
# test's own, reading back what it set through list(): two htb classes, one
# under the other, listed with their parent, every option and the level the
# kernel gives them; the adds refused (EEXIST, EINVAL for a rate of zero or
# left out, ENOENT for a discipline the device has not), and the one that raises
# before it is sent, with a table for a kind that takes none; rates past 32
# bits; a change, whose options are the whole set, and one of a class that is
# not there (ENOENT); a pfifo under a class, which has no classes of its own
# (EINVAL); the deletes, EBUSY while a class has one under it; and the list,
# which is of one device, empty for an ifindex no device has and raising without
# one. A class of fq_codel, which makes its own, raises EOPNOTSUPP, and a class
# of a drr under an htb class takes and lists its options as a string, in one
# list with the htb's, each under its kind: each skips on a kernel without the
# module. The script leaves a class, which tc reads back with the same rates
# (skips without tc). Skips on a kernel without sch_htb, without nsenter, or
# from a pid namespace other than the initial one, whose pids are not the ones
# socket.new reads.
#
# Usage: sudo bash tests/netlink/class.sh

SCRIPT="tests/netlink/class"
MODULE="luasocket"
NETNS="lunatik_class"
DEV="lunatikcl0"
PLAIN="lunatikcl1"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"
source "$(dirname "$(readlink -f "$0")")/../netns.sh"

cleanup() {
	lunatik stop "$SCRIPT" 2> /dev/null
	netns_down
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 10

cat /sys/module/$MODULE/refcnt > /dev/null 2>&1 || skip_script "$MODULE not loaded"
command -v nsenter > /dev/null 2>&1 || skip_script "class: nsenter not available"
initpidns || skip_script "class: suite runs in a pid namespace of its own"
modprobe sch_htb 2> /dev/null || skip_script "class: the kernel has no sch_htb"
modprobe sch_fq_codel 2> /dev/null && FQ_CODEL=true || FQ_CODEL=false
modprobe sch_drr 2> /dev/null && DRR=true || DRR=false
netns_up || skip_script "class: cannot create a network namespace"
ip -n "$NETNS" link add "$DEV" type dummy 2> /dev/null && ip -n "$NETNS" link add "$PLAIN" type dummy 2> /dev/null ||
	skip_script "class: cannot create a dummy device"
echo "return {holder = $NSPID, fq_codel = $FQ_CODEL, drr = $DRR}" > "$PIDMOD"

mark_dmesg
run_script "$SCRIPT"
rm -f "$PIDMOD"
check_dmesg || { ktap_totals; exit 1; }

dmesg | grep -q "netlink tc: a task's namespace is refused: EOPNOTSUPP" && skip_script "class: this kernel refuses a task's namespace"

dmesg | grep -q "netlink class: added" || fail "add did not create the classes"
ktap_pass "class:add: a class and one under it are listed with their options"

dmesg | grep -q "netlink class: add refusals" || fail "a bad add did not raise"
ktap_pass "class:add: raises EEXIST, EINVAL and ENOENT, and for a table of a kind that takes none"

dmesg | grep -q "netlink class: 64-bit rates" || fail "a rate past 32 bits was lost"
ktap_pass "class:add, class:change: a rate past 32 bits is listed whole"

dmesg | grep -q "netlink class: changed" || fail "change did not set the options"
ktap_pass "class:change: the options are the whole set, and raises ENOENT"

dmesg | grep -q "netlink class: discipline under a class" || fail "a class did not take a discipline"
ktap_pass "qdisc:add, qdisc:del: a class is a discipline's parent"

dmesg | grep -q "netlink class: deleted" || fail "del did not remove the classes"
ktap_pass "class:del: raises EBUSY and ENOENT, and the classes are gone"

dmesg | grep -q "netlink class: list by ifindex" || fail "list did not read the ifindex"
ktap_pass "class:list: empty for an ifindex no device has, and raises without one"

if [ "$FQ_CODEL" = true ]; then
	dmesg | grep -q "netlink class: a discipline that makes its own" || fail "a class of fq_codel did not raise"
	ktap_pass "class:add: raises EOPNOTSUPP under fq_codel, which makes its own"
else
	ktap_skip "class:add: raises EOPNOTSUPP under fq_codel, which makes its own: the kernel has no sch_fq_codel"
fi

if [ "$DRR" = true ]; then
	dmesg | grep -q "netlink class: string options" || fail "a class of drr did not take a string"
	ktap_pass "class:add, class:change, class:list: a kind with no table takes a string, beside the htb's"
else
	ktap_skip "class:add, class:change, class:list: a kind with no table takes a string, beside the htb's: the kernel has no sch_drr"
fi

if command -v tc > /dev/null 2>&1; then
	shown=$(tc -n "$NETNS" class show dev "$DEV")
	grep -qE '^class htb 1:10 root .*prio 3 rate (8Mbit|8000Kbit) ceil (16Mbit|16000Kbit) ' <<< "$shown" ||
		{ comment "$shown"; fail "tc reads another class"; }
	ktap_pass "class:add: tc reads the same rates"
else
	ktap_skip "class:add: tc reads the same rates: tc not available"
fi

ktap_totals

