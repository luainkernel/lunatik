#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests skb:copy() on a FRAGLIST GSO skb, on a GSO skb of another type and on a
# plain one, and skb:forward() on the FRAGLIST one.
#
# A veth pair joins the initial namespace to one of the test's own. The end in the
# initial namespace aggregates UDP with fraglist GRO (rx-gro-list), and the end in
# the other namespace segments UDP in software (tx-udp-segmentation off). A socat
# there sends one datagram of SEGMENTS segments with UDP_SEGMENT: the segments
# leave in one transmit, before the receive softirq runs, so one NAPI poll
# aggregates them into a single FRAGLIST GSO skb. A PRE_ROUTING hook on that end
# copies it, which raises "FRAGLIST GSO skbs cannot be copied" before the copy
# linearizes the packet; a build without the check raises "not enough memory"
# after skb_copy's WARN_ON_ONCE. A lone datagram of one segment arrives as a plain
# skb, whose copy has the length of the original. With the segmentation turned
# back on, a datagram of GSO_SEGMENTS segments crosses the veth as one UDP GSO skb,
# which GRO passes as it came, and its copy has the length of the original too.
# The hook tells the three apart by their length and drops them. Skips without
# veth, socat or ethtool, or on a veth without fraglist GRO.
#
# Once copy() has refused the FRAGLIST GSO skb, which leaves it as it came, the hook
# calls forward() on it with no call that linearizes it, so the copy sent shares its
# frag_list. The copy goes back out of the end it came in on with the headers it
# arrived with, addressed to that end, and crosses the veth whole, since veth takes a
# FRAGLIST GSO skb unsegmented by default. The IP stack of the other end drops it as
# another host's, so a packet socket there reads it, bound to ETH_P_IP, which leaves
# out what that end sends. The payload is drawn per run, a line of letters for each
# segment, which tells it from the headers before it: a copy that loses, repeats or
# reorders a segment fails there. A net_dev_start_xmit event, in a tracing instance of
# the test's own, counts what the hook's end transmits with every segment past the
# first outside the head, which is the copy alone: an skb linearized before forward(),
# or a copy sent linear, fails there. The case skips without AF_PACKET or the event.
#
# Usage: sudo bash tests/skb/copy.sh

SCRIPT="tests/skb/copy"
IFACE="lunatikcopy0"
PEER="lunatikcopy1"
NETNS="lunatik_copy"
INSTANCE="lunatik_copy"
TARGET="10.199.2.1"
MAC="02:00:00:c7:02:01" # given at creation: a host process, as udev, may replace a random address
SOURCE="10.199.2.2"
PORT=5565
SEGMENT=1000   # SEGMENT in copy.lua
SEGMENTS=8     # SEGMENTS in copy.lua
GSO_SEGMENTS=4 # GSO_SEGMENTS in copy.lua
SOL_UDP=17
UDP_SEGMENT=103
AF_PACKET=17
SOCK_DGRAM=2
ETH_P_IP="0800"
FRAGLIST="copy: refuses a FRAGLIST GSO skb"
PLAIN="copy: copies a plain skb"
GSO="copy: copies a GSO skb that is not FRAGLIST"
FORWARD="copy: forward() sends a copy of a FRAGLIST GSO skb, and the peer reads each segment whole"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

TMP=$(mktemp -d)

cleanup() {
	lunatik stop "$SCRIPT" 2>/dev/null
	ip netns pids "$NETNS" 2>/dev/null | xargs -r kill 2>/dev/null
	ip netns del "$NETNS" 2>/dev/null
	ip link del "$IFACE" 2>/dev/null
	xmit_remove "$INSTANCE"
}
trap 'cleanup; rm -rf "$TMP"' EXIT
cleanup

skip_all() {
	echo "# SKIP: $1"
	ktap_skip "$FRAGLIST"
	ktap_skip "$PLAIN"
	ktap_skip "$GSO"
	ktap_skip "$FORWARD"
	ktap_skip "no Lua errors, kernel warnings or oopses"
	ktap_totals
	exit 0
}

verdict() {
	local cell="$1" title="$2"
	local failed=$(echo "$out" | grep -o "skb copy: $cell FAIL.*" | head -1)
	if [ -n "$failed" ]; then
		ktap_fail "$title: $failed"
	elif echo "$out" | grep -q "skb copy: $cell ok"; then
		ktap_pass "$title"
	else
		ktap_fail "$title: the hook never reached it"
	fi
}

# send <segments>: one datagram of that many SEGMENT bytes, with UDP_SEGMENT
send() {
	ip netns exec "$NETNS" socat -u -b $((SEGMENT * $1)) "OPEN:$TMP/sent,readbytes=$((SEGMENT * $1))" \
		"UDP:$TARGET:$PORT,setsockopt-int=$SOL_UDP:$UDP_SEGMENT:$SEGMENT" 2> /dev/null
}

# keeps each IPv4 packet the peer receives, and returns once the socket is bound and running
capture() {
	ip netns exec "$NETNS" socat -u "SOCKET-RECV:$AF_PACKET:$SOCK_DGRAM:0:x$ETH_P_IP$(printf %032d 0)" STDOUT \
		> "$TMP/packets" 2> /dev/null &
	TRIES=20 awaited ip netns exec "$NETNS" grep -qs " $ETH_P_IP  *0  *1 " /proc/net/packet
}

received() { LC_ALL=C grep -ao "[a-z]\{$((SEGMENT - 1))\}\$" "$TMP/packets" | cmp -s - "$TMP/sent"; }

verdict_forward() {
	if ! awaited received; then
		ktap_fail "$FORWARD: the peer read $(wc -c < "$TMP/packets") bytes, which do not carry the payload sent"
		return
	fi
	local transmitted=$(xmit_hits "$INSTANCE")
	if [ "$transmitted" -ne 1 ]; then
		ktap_fail "$FORWARD: $transmitted transmissions with the segments in a frag_list, not the copy's alone"
	else
		ktap_pass "$FORWARD"
	fi
}

ktap_header
ktap_plan 5

command -v socat > /dev/null 2>&1 || skip_all "socat unavailable"
command -v ethtool > /dev/null 2>&1 || skip_all "ethtool unavailable"

ip netns add "$NETNS"
ip link add "$IFACE" address "$MAC" type veth peer name "$PEER" netns "$NETNS" 2> /dev/null ||
	skip_all "cannot create a veth pair"
ip addr add "$TARGET/30" dev "$IFACE"
ip -n "$NETNS" addr add "$SOURCE/30" dev "$PEER"
# keep IPv6's link-up traffic off the poll that aggregates the datagram
ip netns exec "$NETNS" sysctl -qw "net.ipv6.conf.$PEER.disable_ipv6=1" 2> /dev/null
ip link set "$IFACE" up
ip -n "$NETNS" link set "$PEER" up
ethtool -K "$IFACE" gro on rx-gro-list on 2> /dev/null || skip_all "no fraglist GRO on veth"
ip netns exec "$NETNS" ethtool -K "$PEER" tx-udp-segmentation off 2> /dev/null ||
	skip_all "cannot turn UDP segmentation offload off on veth"

# pin the neighbor entries so ARP never holds a datagram back
PEER_MAC=$(ip netns exec "$NETNS" cat "/sys/class/net/$PEER/address")
ip neigh replace "$SOURCE" lladdr "$PEER_MAC" dev "$IFACE" nud permanent
ip -n "$NETNS" neigh replace "$TARGET" lladdr "$MAC" dev "$PEER" nud permanent

tr -dc a-z < /dev/urandom | fold -w $((SEGMENT - 1)) | head -n "$SEGMENTS" > "$TMP/sent"
capture
unforwarded=""
if [ ! -e /proc/net/packet ]; then
	unforwarded="no AF_PACKET support"
elif ! xmit_place "$INSTANCE" "data_len >= $((SEGMENT * (SEGMENTS - 1))) && name == \"$IFACE\""; then
	unforwarded="couldn't trace net:net_dev_start_xmit in an instance of its own"
fi

mark_dmesg
run_script --context=softirq "$SCRIPT"

send "$SEGMENTS"
send 1
ip netns exec "$NETNS" ethtool -K "$PEER" tx-udp-segmentation on
send "$GSO_SEGMENTS"

TRIES=100 awaited dmesg_reaches "skb copy: " 3
lunatik stop "$SCRIPT"

out=$(dmesg_since)
verdict fraglist "$FRAGLIST"
verdict plain "$PLAIN"
verdict gso "$GSO"
if [ -n "$unforwarded" ]; then
	ktap_skip "$FORWARD: $unforwarded"
else
	verdict_forward
fi
check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"
ktap_totals

