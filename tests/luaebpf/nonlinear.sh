#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests skb:data() on an skb that is not linear, which BPF_PROG_TEST_RUN builds only from v6.19:
# the compiled TC program is attached with tc to the egress of a veth pair whose peer sits in a
# network namespace, as the tc suite attaches its own. It lets a packet shorter than PAYLOAD
# bytes out, and on a longer one drops it where '#' on skb:data() is #skb and the packet's last
# byte is FILL, letting it out otherwise.
#   - a ping shorter than PAYLOAD bytes is answered, and of two of PAYLOAD bytes, which
#     ip_append_data builds linear, the one of OTHER is answered and the one of FILL is dropped:
#     the program runs on what the device sends and reads a linear skb's packet, where a program
#     that stopped drops both
#   - a TCP segment carrying PAYLOAD bytes of FILL from the host to a listener in the namespace,
#     whose payload tcp_sendmsg keeps in page fragments, so that its last byte lies past the
#     linear head, never reaches the listener, while one of other bytes does: the program read
#     the whole skb's length and a byte past the head, as the kernel's skb:data() does in a tc
#     callback, where a program that stopped at skb:data() drops both
#   - the same program attached at the host side's ingress instead, in a run of its own, answers
#     the same pings and segments the namespace sends the host the same way: cls_bpf pushes the
#     MAC header back before it runs the program there, and the segment arrives as tcp_sendmsg
#     built it
#   - a ping of LARGEST bytes of FILL, a packet of 65549 with its headers, which the veth's MTU
#     lets out whole, is dropped, while one of other bytes is answered, at either attachment: the
#     program read the last byte of a packet past 65535 bytes, where a read held to the offsets a
#     packet pointer takes stops and drops both
# The device cases skip without socat or tc.
#
# Usage: sudo bash tests/luaebpf/nonlinear.sh

IFACE="luaebpf0"
PEER="luaebpf1"
NETNS="lunatik_luaebpf"
HOST="10.197.0.1"
MAC="02:00:00:00:c5:01" # given at creation: a host process, as udev, may replace a random address
TARGET="10.197.0.2"
PORT=5570
PAYLOAD=1024 # PAYLOAD in nonlinear.bpf.lua
FILL="X"     # FILL in nonlinear.bpf.lua
OTHER="Y"
MTU=65535     # the largest a veth takes, so that the largest IPv4 datagram leaves in one packet
LARGEST=65507 # the most a ping carries: a datagram of 65535 bytes, 65549 with the Ethernet header
LINEAR="luaebpf: a linear skb is read through skb:data() and answers the program's verdict"
SEGMENT="luaebpf: an skb that is not linear is read whole through skb:data(), past its linear head"
BEYOND="luaebpf: a packet past 65535 bytes is read through skb:data() to its last byte"
INGRESS=" at ingress"

DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"
source "$DIR/common.sh"

# common.sh's cleanup, and the device, the namespace and the listener the case adds
teardown() {
	tc qdisc del dev "$IFACE" clsact 2>/dev/null
	pkill -f "TCP-LISTEN:$PORT," 2>/dev/null
	ip netns del "$NETNS" 2>/dev/null
	ip link del "$IFACE" 2>/dev/null
	cleanup
}

# runs a command in the namespace named, or on the host where it names none
inside() {
	local netns="$1"
	shift
	if [ -n "$netns" ]; then
		ip netns exec "$netns" "$@"
	else
		"$@"
	fi
}

listening() {
	inside "$1" ss -Hltn "sport = :$PORT" | grep -q .
}

ended() {
	! kill -0 "$listener" 2>/dev/null
}

# a segment carrying PAYLOAD bytes of the byte given, from one side to a listener on the other,
# which is stopped once the sender has gone, as one whose segment was dropped never ends; sets
# received
transfer() {
	local from="$1" to="$2" address="$3" byte="$4"
	rm -f "$LUAEBPF_WORK/received"
	inside "$to" socat -u "TCP-LISTEN:$PORT,reuseaddr" "CREATE:$LUAEBPF_WORK/received" &
	listener=$!
	awaited listening "$to"
	head -c "$PAYLOAD" /dev/zero | tr '\0' "$byte" | inside "$from" timeout 5 socat -u - "TCP:$address:$PORT" 2>/dev/null
	awaited ended
	pkill -f "TCP-LISTEN:$PORT," 2>/dev/null
	wait "$listener" 2>/dev/null
	received=$(stat -c %s "$LUAEBPF_WORK/received" 2>/dev/null)
}

# a ping carrying the count given of the byte given, from one side to an address on the other
pinged() {
	local from="$1" address="$2" bytes="$3" byte="$4"
	inside "$from" ping -c 1 -W 1 -s "$bytes" -p "$(printf %x "'$byte")" "$address" > /dev/null 2>&1
}

# from one side to an address on the other, a ping shorter than PAYLOAD bytes, one of PAYLOAD bytes
# of OTHER and one of FILL, a segment of OTHER and one of FILL to a listener there, and a ping of
# LARGEST bytes of OTHER and one of FILL; sets short, longother, long, other, filled, largestother
# and largest
exchange() {
	local from="$1" to="$2" address="$3"
	inside "$from" ping -c 1 -W 1 "$address" > /dev/null 2>&1
	short=$?
	pinged "$from" "$address" "$PAYLOAD" "$OTHER"
	longother=$?
	pinged "$from" "$address" "$PAYLOAD" "$FILL"
	long=$?
	transfer "$from" "$to" "$address" "$OTHER"
	other=$received
	transfer "$from" "$to" "$address" "$FILL"
	filled=$received
	pinged "$from" "$address" "$LARGEST" "$OTHER"
	largestother=$?
	pinged "$from" "$address" "$LARGEST" "$FILL"
	largest=$?
}

# what the exchange owes, under the titles with the suffix a run names: the long ping, the segment
# and the largest ping of FILL dropped by the program's verdict, and the long ping, the segment and
# the largest ping of OTHER let through
verdicts() {
	local where="$1"
	if [ "$short" -ne 0 ]; then
		ktap_fail "$LINEAR$where: a ping shorter than $PAYLOAD bytes was not answered"
	elif [ "$longother" -ne 0 ]; then
		ktap_fail "$LINEAR$where: a ping of $PAYLOAD bytes of $OTHER was not answered"
	elif [ "$long" -eq 0 ]; then
		ktap_fail "$LINEAR$where: the ping of $FILL was answered, so the program did not read its last byte"
	else
		ktap_pass "$LINEAR$where"
	fi
	if [ "$other" != "$PAYLOAD" ]; then
		ktap_fail "$SEGMENT$where: the listener received '${other:-nothing}' of the $OTHER segment, not $PAYLOAD bytes"
	elif [ "${filled:-0}" != 0 ]; then
		ktap_fail "$SEGMENT$where: the listener received $filled bytes of the $FILL segment, which the program let through"
	else
		ktap_pass "$SEGMENT$where"
	fi
	if [ "$largestother" -ne 0 ]; then
		ktap_fail "$BEYOND$where: a ping of $LARGEST bytes of $OTHER was not answered"
	elif [ "$largest" -eq 0 ]; then
		ktap_fail "$BEYOND$where: the ping of $FILL was answered, so the program did not read its last byte"
	else
		ktap_pass "$BEYOND$where"
	fi
}

trap teardown EXIT
teardown

luaebpf_start 7

output=$(luaebpf_compile nonlinear) || { comment "$output"; fail "luaebpf: nonlinear.bpf.lua did not compile"; }
output=$(luaebpf_loadall nonlinear) || { comment "$output"; fail "luaebpf: the program did not verify"; }
ktap_pass "luaebpf: a program reading skb:data() verifies"

for tool in socat tc; do
	if ! command -v "$tool" >/dev/null; then
		ktap_skip "$LINEAR: $tool is not installed"
		ktap_skip "$SEGMENT: $tool is not installed"
		ktap_skip "$BEYOND: $tool is not installed"
		ktap_skip "$LINEAR$INGRESS: $tool is not installed"
		ktap_skip "$SEGMENT$INGRESS: $tool is not installed"
		ktap_skip "$BEYOND$INGRESS: $tool is not installed"
		ktap_totals
		exit 0
	fi
done

ip netns add "$NETNS"
ip link add "$IFACE" address "$MAC" mtu "$MTU" type veth peer name "$PEER" mtu "$MTU"
ip link set "$PEER" netns "$NETNS"
ip addr add "$HOST/24" dev "$IFACE"
ip link set "$IFACE" up
ip netns exec "$NETNS" ip addr add "$TARGET/24" dev "$PEER"
ip netns exec "$NETNS" ip link set "$PEER" up
tc qdisc add dev "$IFACE" clsact
tc filter add dev "$IFACE" egress bpf da object-pinned "$LUAEBPF_PINS/nonlinear" \
	|| fail "luaebpf: the program could not be attached"
exchange "" "$NETNS" "$TARGET"
verdicts ""

tc filter del dev "$IFACE" egress
tc filter add dev "$IFACE" ingress bpf da object-pinned "$LUAEBPF_PINS/nonlinear" \
	|| fail "luaebpf: the program could not be attached at ingress"
exchange "$NETNS" "" "$HOST"
verdicts "$INGRESS"

teardown

check_dmesg
ktap_totals
[ $KTAP_FAIL -eq 0 ]

