#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests where skb:forward() in a netfilter hook refuses a packet and where it sends a copy.
#
# A ping over an ipip tunnel reaches LOCAL_OUT with the outer packet's MAC header at the inner
# IPv4 header, past skb->data by the outer header: forward() refuses it with "MAC header past
# the data", and the hook drops it. A ping to the loopback address reaches PRE_ROUTING on lo
# with its MAC header before skb->data: forward() sends a copy back out through lo, and the
# hook sees the copy arrive. The tunnel's remote end is its local one, so a second ping over it
# comes back decapsulated to PRE_ROUTING on the tunnel with its MAC header at skb->data:
# forward() sends a copy back into the tunnel, and the hook sees that one arrive too. That hook
# counts echo requests only, since an echo reply carries the ping's mark where
# net.ipv4.fwmark_reflect is set and would pass for the copy. After forward() the hook flips
# the last byte of the original through its view, and the copy arrives with the byte as it was:
# a build that sends a clone, whose head lo transmits as the original's, fails the lo case on
# it, while ip_tunnel_xmit gives a clone a head of its own before the write. On lo the hook
# also writes a byte drawn per run into the Ethernet source address before forward() and flips
# it after, and the copy arrives with the drawn byte, so a build that pushes the copy over its
# headroom unwritten fails there too. A second ping to the loopback address has the hook make a
# copy of the original and take its views, forward() the copy, resize it and only then write
# through those views: the frame the copy sent arrives with both bytes as they were, so a build
# whose forward() leaves the copy's head shared, which the resize then reallocates under the
# views, fails there. The tunnel runs over loopback and needs only the ipip
# module; its cases skip without it. A luaskb without the refusal pushes the copy below its
# head and panics the host, so the tunnel's cases also skip unless the loaded luaskb is the
# installed one and the installed one carries the refusal.
#
# A TCP segment to the loopback address carries its payload in page frags, which the copy
# forward() sends shares with it. A PRE_ROUTING hook picks it by an SO_PRIORITY only a privileged
# process may set, makes no call that would linearize it, forwards it and drops it, as it does
# each time TCP sends it again, so the peer reads the payload from a copy alone, compared with the
# bytes sent: a build whose copy loses the frags fails there. A net_dev_start_xmit event, in a
# tracing instance of the test's own, counts what lo transmits with the whole payload in frags,
# twice for each segment forwarded, the original and its copy: a segment linearized before
# forward(), or a copy sent linear, fails there. The case skips without socat or the event.
#
# Usage: sudo bash tests/skb/forward.sh

SCRIPT="tests/skb/forward"
MODULE="luaskb"
REFUSAL="MAC header past the data" # REFUSAL in forward.lua
TUNNEL="lunatikfwd0"
LOCAL="127.0.0.1"
INNER="10.199.1.1"
PEER="10.199.1.2"
PAST_MARK=1291   # PAST_MARK in forward.lua
BEFORE_MARK=1292 # BEFORE_MARK in forward.lua
AT_MARK=1293     # AT_MARK in forward.lua
COPY_MARK=1294   # COPY_MARK in forward.lua
PORT=5573
PRIORITY=$((0x23510000)) # PRIORITY in forward.lua
PAYLOAD=3511             # PAYLOAD in forward.lua
PAST="forward: refuses a MAC header past the data"
BEFORE="forward: sends a copy of its own when the MAC header precedes the data"
AT="forward: sends a copy of its own when the MAC header is at the data"
COPY="forward: a copy's resize after forward() leaves the views it took on the head they read"
PAGED="forward: sends a copy of a segment whose payload is in page frags, and the peer reads it whole"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

INSTANCE="$TRACING/instances/lunatik_forward"
EVENT="$INSTANCE/events/net/net_dev_start_xmit"
TMP=$(mktemp -d)

IPIP_LOADED=0
cleanup() {
	lunatik stop "$SCRIPT" 2>/dev/null
	ip link del "$TUNNEL" 2>/dev/null
	[ "$IPIP_LOADED" = 1 ] && modprobe -r ipip 2>/dev/null
	pkill -f "TCP-LISTEN:$PORT," 2>/dev/null
	if [ -d "$INSTANCE" ]; then
		echo 0 > "$EVENT/enable" 2>/dev/null
		rmdir "$INSTANCE"
	fi
}
trap 'cleanup; rm -rf "$TMP"' EXIT
cleanup

verdict() {
	local cell="$1" title="$2"
	local failed=$(echo "$out" | grep -o "skb forward: $cell FAIL.*" | head -1)
	if [ -n "$failed" ]; then
		ktap_fail "$title: $failed"
	elif echo "$out" | grep -q "skb forward: $cell ok"; then
		ktap_pass "$title"
	else
		ktap_fail "$title: the hook never reached it"
	fi
}

# counts what lo transmits with the whole payload in page frags
trace_paged() {
	mkdir "$INSTANCE" && echo "data_len == $PAYLOAD && name == \"lo\"" > "$EVENT/filter" &&
		echo 1 > "$EVENT/enable"
}

# one payload drawn per run to a peer that keeps what it reads; each side is bounded, since a build
# that loses the payload never ends the connection
send_paged() {
	head -c "$PAYLOAD" /dev/urandom > "$TMP/sent"
	timeout 10 socat -u "TCP-LISTEN:$PORT,reuseaddr" STDOUT > "$TMP/received" 2>/dev/null &
	local peer=$!
	TRIES=20 awaited listens -t "$PORT"
	timeout 5 socat -u STDIN "TCP4:$LOCAL:$PORT,priority=$PRIORITY" < "$TMP/sent" 2>/dev/null
	wait "$peer"
}

verdict_paged() {
	local forwarded=$(echo "$out" | grep -c "skb forward: paged sent")
	local transmitted=$(grep -c "net_dev_start_xmit:" "$INSTANCE/trace")
	if [ "$forwarded" -eq 0 ]; then
		ktap_fail "$PAGED: the hook never forwarded it"
	elif ! cmp -s "$TMP/sent" "$TMP/received"; then
		ktap_fail "$PAGED: the peer read $(wc -c < "$TMP/received") bytes, which are not the $PAYLOAD sent"
	elif [ "$transmitted" -ne $((2 * forwarded)) ]; then
		ktap_fail "$PAGED: $transmitted transmissions in page frags, not the original and the copy of $forwarded"
	else
		ktap_pass "$PAGED"
	fi
}

ktap_header
ktap_plan 5

cat /sys/module/$MODULE/refcnt > /dev/null 2>&1 || {
	echo "# SKIP: $MODULE not loaded"
	ktap_skip "$PAST"
	ktap_skip "$AT"
	ktap_skip "$BEFORE"
	ktap_skip "$COPY"
	ktap_skip "$PAGED"
	ktap_totals
	exit 0
}

skip=""
if ! carries $MODULE "$REFUSAL"; then
	skip="the loaded $MODULE does not carry the refusal: forward() would panic the host"
else
	lsmod | grep -q "^ipip " || { modprobe ipip 2>/dev/null && IPIP_LOADED=1; }
	ip link add "$TUNNEL" type ipip local "$LOCAL" remote "$LOCAL" 2>/dev/null || skip="ipip unavailable"
fi
if [ -z "$skip" ]; then
	ip addr add "$INNER/32" dev "$TUNNEL"
	ip link set "$TUNNEL" up
	ip route add "$PEER/32" dev "$TUNNEL"
fi

unpaged=""
if ! command -v socat > /dev/null 2>&1; then
	unpaged="socat unavailable"
elif ! trace_paged 2>/dev/null; then
	unpaged="couldn't trace net:net_dev_start_xmit in an instance of its own"
fi

mark_dmesg
run_script --context=softirq "$SCRIPT"
if [ -z "$skip" ]; then
	for mark in "$PAST_MARK" "$AT_MARK"; do
		ping -c 1 -W 1 -m "$mark" -I "$TUNNEL" "$PEER" > /dev/null 2>&1
	done
fi
for mark in "$BEFORE_MARK" "$COPY_MARK"; do
	ping -c 1 -W 1 -m "$mark" "$LOCAL" > /dev/null 2>&1
done
[ -z "$unpaged" ] && send_paged
lunatik stop "$SCRIPT" 2>/dev/null

out=$(dmesg_since)
check_dmesg || { ktap_totals; exit 1; }
if [ -n "$skip" ]; then
	echo "# SKIP: $skip"
	ktap_skip "$PAST"
	ktap_skip "$AT"
else
	verdict past "$PAST"
	verdict at "$AT"
fi
verdict before "$BEFORE"
verdict copy "$COPY"
if [ -n "$unpaged" ]; then
	ktap_skip "$PAGED: $unpaged"
else
	verdict_paged
fi
ktap_totals

