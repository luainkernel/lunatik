#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests netlink.channel end to end FROM SOFTIRQ: a softirq runtime registers a
# generic netlink family ("lunatiktest"), unicasts to an absent port id (which
# must return false), and installs a PRE_ROUTING netfilter hook that, on
# received traffic (NET_RX softirq), both multicasts to the group and unicasts
# to a fixed port id. A userspace subscriber (built with gcc) binds to that port
# id and joins the group, and receives both messages, proving kernel-to-
# userspace multicast and unicast delivery from softirq. On its first packet the
# hook also calls netlink.channel.new, which registers a family and sleeps, and must
# be refused there; the name is empty so that a build without that refusal raises
# on the name instead of registering a family from softirq. The same script run
# percpu is refused at load, since every runtime would register the one family,
# and the same script run in a hardirq runtime is refused by netlink.channel.new,
# before the netfilter registration that would raise there too.
# Its body refuses, as out of bounds, a port id past 32 bits or negative and a
# command past 8 bits or negative, each with low bits a truncating build would
# send to, and takes both at the top of their range; a family name with a NUL,
# where the kernel would end it, is refused with "contains zeros", be the NUL
# inside it or at its start, and leaves no family under the part before the NUL,
# and one of GENL_NAMSIZ bytes is refused for its length; it refuses a unicast to
# port id 0, the kernel's, and a family named with the empty string, with
# GENL_NAMSIZ bytes, which leave no room for the terminator, or with the name it
# registered, which genl_register_family answers with EEXIST, and registers the
# longest name. Once the script stops, neither family it registered is left.
#
# Three calls meet two of the refusals, and the case asserts that the earlier
# one answers. The script run percpu in a hardirq runtime raises the percpu
# refusal, not the hardirq one. channel_armed.lua resumes a hardirq runtime and a
# percpu softirq set past their bodies, where the call raises the armed refusal,
# not the hardirq or the percpu one; that call runs under the runtime's spinlock,
# so its name is empty too.
#
# Usage: sudo bash tests/netlink/channel.sh

SCRIPT="tests/netlink/channel"
ARMED="tests/netlink/channel_armed"
MODULE="luanetlink"
FAMILY="lunatiktest"
LONGEST="xxxxxxxxxxxxxxx" # GENL_NAMSIZ - 1 bytes
CUT="lunatik_cut" # what precedes the NUL in a name the script tries
DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"

cleanup() {
	kill "$SUB_PID" 2>/dev/null
	lunatik stop "$SCRIPT" 2>/dev/null
	lunatik stop "$ARMED" 2>/dev/null
	rm -f "$SUB_BIN" "$SUB_OUT" "$SUB_ERR"
}
trap cleanup EXIT
cleanup

SUB_BIN="$(mktemp)"
SUB_OUT="$(mktemp)"
SUB_ERR="$(mktemp)"

ktap_header
ktap_plan 12

cat /sys/module/$MODULE/refcnt > /dev/null 2>&1 || skip_script "$MODULE not loaded"
command -v genl > /dev/null 2>&1 || skip_script "channel: genl tool unavailable"

build_peer "$DIR/channel_subscriber.c" "$SUB_BIN" || skip_script "channel: no subscriber, without gcc or failing to build"

if run_test "$ARMED"; then
	ktap_pass "channel: netlink.channel.new from an armed hardirq or percpu softirq runtime raises"
else
	ktap_fail "channel: netlink.channel.new from an armed hardirq or percpu softirq runtime raises"
fi

for context in softirq hardirq; do
	output=$(lunatik run --context=$context --percpu "$SCRIPT" 2>&1)
	echo "$output" | grep -q "not allowed in a percpu runtime" || fail "percpu $context run did not refuse the channel: $output"
	genl ctrl get name "$FAMILY" > /dev/null 2>&1 && fail "the refused percpu $context run left $FAMILY registered"
	ktap_pass "channel: a percpu $context runtime is refused at load"
done

output=$(lunatik run --context=hardirq "$SCRIPT" 2>&1)
echo "$output" | grep -q "not allowed in a hardirq runtime" || fail "hardirq run did not refuse the channel: $output"
genl ctrl get name "$FAMILY" > /dev/null 2>&1 && fail "the refused hardirq run left $FAMILY registered"
ktap_pass "channel: a hardirq runtime is refused at load"

mark_dmesg
run_script --context=softirq "$SCRIPT"
check_dmesg || { ktap_totals; exit 1; }

dmesg_since | grep -q "netlink channel: unicast to absent peer returns false" || fail "unicast did not return false"
ktap_pass "channel: unicast to an absent port id returns false"

dmesg_since | grep -q "netlink channel: a port id or command past its range is refused" || fail "a port id or command past its range was not refused"
ktap_pass "channel: a port id or command past its range is refused as out of bounds"

dmesg_since | grep -q "netlink channel: unicast to port id 0 is refused" || fail "a unicast to port id 0 was not refused"
ktap_pass "channel: a unicast to port id 0 is refused"

dmesg_since | grep -q "netlink channel: new refuses an empty, too long or registered name, or one with a NUL" || fail "netlink.channel.new took a name it should refuse"
genl ctrl get name "$CUT" > /dev/null 2>&1 && fail "a name refused for its NUL left $CUT registered"
ktap_pass "channel: new refuses an empty name, one of GENL_NAMSIZ bytes, one with a NUL and a registered one"

# the family is now registered; resolve its multicast group id (the group line
# is the only one with an "ID-0x" token; the family id prints as "ID: 0x")
GRP=$(genl ctrl get name "$FAMILY" 2>/dev/null \
	| grep -oiE 'ID-0x[0-9a-fA-F]+' | head -1 | sed 's/^[Ii][Dd]-//')
[ -n "$GRP" ] || fail "could not resolve multicast group for family $FAMILY"

"$SUB_BIN" "$GRP" > "$SUB_OUT" 2> "$SUB_ERR" &
SUB_PID=$!
awaited grep -q READY "$SUB_ERR" 2>/dev/null || fail "subscriber not ready: $(cat "$SUB_ERR")"

# generate loopback traffic; the received packet fires PRE_ROUTING in NET_RX softirq
for _ in $(seq 1 5); do echo x > /dev/udp/127.0.0.1/9999 2>/dev/null; sleep 0.1; done

wait "$SUB_PID" 2>/dev/null
check_dmesg || { ktap_totals; exit 1; }

grep -q "channel multicast ok" "$SUB_OUT" || fail "subscriber did not receive the softirq multicast"
ktap_pass "channel: userspace received a multicast sent from a softirq hook"

grep -q "channel unicast ok" "$SUB_OUT" || fail "subscriber did not receive the softirq unicast"
ktap_pass "channel: userspace received a unicast sent from a softirq hook"

dmesg_since | grep -q "netlink channel: new from a hook is refused" || fail "netlink.channel.new was not refused from a hook"
ktap_pass "channel: netlink.channel.new from a softirq hook raises"

lunatik stop "$SCRIPT" 2>/dev/null
genl ctrl get name "$FAMILY" > /dev/null 2>&1 && fail "$FAMILY outlived the script's stop"
genl ctrl get name "$LONGEST" > /dev/null 2>&1 && fail "$LONGEST outlived the script's stop"
ktap_pass "channel: a stop unregisters every family the script registered"

ktap_totals

