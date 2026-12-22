#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests netlink.rt.qdisc() over two dummy devices in a network namespace of the
# test's own, reading back what it set through list(): an htb added at the root
# with a table of options; the adds the kernel refuses (EEXIST for the same
# discipline and for another kind there, ENOENT for a kind it has not, ENODEV
# for an ifindex no device has) and the one with no handle, which raises before
# it is sent; a pfifo, whose options are a string, added and changed, by its
# kind and by its handle alone; a table refused for it, by the kind's name; the
# changes the kernel refuses (ENOENT for a handle no discipline has, EINVAL for
# another kind and for htb, which has no change operation); and the deletes,
# with ENOENT where only the default discipline is left and EINVAL for another
# handle. An fq_pie lists its options, which the kernel sends as a nested
# attribute (NLA_F_NESTED), and skips on a kernel without the module. The script
# leaves an htb, which tc reads back with the same options (skips without tc).
# Skips on a kernel without sch_htb, without nsenter, or from a pid namespace
# other than the initial one, whose pids are not the ones socket.new reads.
#
# Usage: sudo bash tests/netlink/qdisc.sh

SCRIPT="tests/netlink/qdisc"
MODULE="luasocket"
NETNS="lunatik_qdisc"
DEV="lunatikqd0"
PLAIN="lunatikqd1"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"
source "$(dirname "$(readlink -f "$0")")/../netns.sh"

cleanup() {
	lunatik stop "$SCRIPT" 2> /dev/null
	netns_down
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 8

cat /sys/module/$MODULE/refcnt > /dev/null 2>&1 || skip_script "$MODULE not loaded"
command -v nsenter > /dev/null 2>&1 || skip_script "qdisc: nsenter not available"
initpidns || skip_script "qdisc: suite runs in a pid namespace of its own"
modprobe sch_htb 2> /dev/null || skip_script "qdisc: the kernel has no sch_htb"
modprobe sch_fq_pie 2> /dev/null && FQ_PIE=true || FQ_PIE=false
netns_up || skip_script "qdisc: cannot create a network namespace"
ip -n "$NETNS" link add "$DEV" type dummy 2> /dev/null && ip -n "$NETNS" link add "$PLAIN" type dummy 2> /dev/null ||
	skip_script "qdisc: cannot create a dummy device"
echo "return {holder = $NSPID, fq_pie = $FQ_PIE}" > "$PIDMOD"

mark_dmesg
run_script "$SCRIPT"
rm -f "$PIDMOD"
check_dmesg || { ktap_totals; exit 1; }

dmesg | grep -q "netlink tc: a task's namespace is refused: EOPNOTSUPP" && skip_script "qdisc: this kernel refuses a task's namespace"

dmesg | grep -q "netlink qdisc: htb added" || fail "add did not create the htb"
ktap_pass "qdisc:add: an htb and its table of options are listed"

dmesg | grep -q "netlink qdisc: add refusals" || fail "a bad add did not raise"
ktap_pass "qdisc:add: raises EEXIST, ENOENT and ENODEV, and with no handle"

dmesg | grep -q "netlink qdisc: string options added" || fail "add did not send a string as it is"
ktap_pass "qdisc:add: a kind with no table takes a string alone, and lists it"

dmesg | grep -q "netlink qdisc: string options changed" || fail "change did not change the options"
ktap_pass "qdisc:change: the options are changed, with the kind and without it"

dmesg | grep -q "netlink qdisc: change refusals" || fail "a bad change did not raise"
ktap_pass "qdisc:change: raises ENOENT and EINVAL, and for a table with no kind"

dmesg | grep -q "netlink qdisc: deleted" || fail "del did not remove the disciplines"
ktap_pass "qdisc:del: the disciplines are gone, and raises EINVAL and ENOENT"

if [ "$FQ_PIE" = true ]; then
	dmesg | grep -q "netlink qdisc: flagged options listed" || fail "list lost the options of an fq_pie"
	ktap_pass "qdisc:list: options sent as a nested attribute are listed"
else
	ktap_skip "qdisc:list: options sent as a nested attribute are listed: the kernel has no sch_fq_pie"
fi

if command -v tc > /dev/null 2>&1; then
	shown=$(tc -n "$NETNS" qdisc show dev "$DEV")
	grep -qE '^qdisc htb 1: root .*r2q 10 default (0x)?10 ' <<< "$shown" || { comment "$shown"; fail "tc reads another htb"; }
	ktap_pass "qdisc:add: tc reads the same handle and options"
else
	ktap_skip "qdisc:add: tc reads the same handle and options: tc not available"
fi

ktap_totals

