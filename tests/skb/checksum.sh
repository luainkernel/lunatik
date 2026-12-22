#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests skb:checksum on packets whose IP length fits them and on packets whose IP length does not.
#
# A LOCAL_OUT netfilter hook takes the first data packet of each sender, picked by its
# SO_PRIORITY, and calls checksum() on it. A UDP datagram over 127.0.0.1 and one over ::1, sent
# without a checksum, their checksum fields zeroed, are summed: the IPv4 header sums to 0, and each
# datagram verifies against its pseudo-header. A TCP segment over 127.0.0.1 and a UDP datagram over
# ::1 sent with one leave CHECKSUM_PARTIAL, whose checksum the device completes from the check
# field: zeroed, that field gets the pseudo-header sum alone, where a build that writes the complete
# checksum there leaves a field the completion sums the segment into a second time. A TCP segment
# whose tot_len is one byte short of its header, a TCP segment and a UDP datagram shrunk with
# skb:resize, whose IP length then runs past their end, and a UDP datagram carrying a destination
# options header, whose payload_len counts that header past where the UDP sum starts, are left
# unchanged byte for byte, as are a UDP datagram over 127.0.0.1 shrunk to 26 bytes with its tot_len
# rewritten to fit, which no longer holds its check field, and a TCP segment whose IHL reads 4,
# below the 5 ip_rcv_core requires; a build without those refusals rewrites the IPv4 header
# checksum of both. A datagram sent without a checksum (SO_NO_CHECK, socket option 11 of SOL_SOCKET,
# 1, over IPv4, and UDP_NO_CHECK6_TX, option 101 of SOL_UDP, 1, over IPv6) leaves CHECKSUM_NONE,
# which resize may cut short of the check field; a TCP segment leaves CHECKSUM_PARTIAL, whose check
# field resize refuses to cut. A UDP datagram over ::1 sent without a checksum, whose first payload
# word makes its sum fold to 0, gets the check field 0xffff, CSUM_MANGLED_0, where a build that
# stores the sum as it comes leaves 0, which an IPv6 receiver drops. A UDP datagram over ::1 from an
# IPPROTO_RAW socket, which writes the IPv6 header itself and so reaches LOCAL_OUT with its
# transport header at the IPv6 header (rawv6_send_hdrinc), is summed as the first ones are: a build
# that sums and writes from the transport header writes the UDP check over the IPv6 header and
# leaves its own 0. A UDP datagram over 127.0.0.1 whose header the hook rewrites as a fragment's gets
# its IPv4 header checksum and keeps every byte past that header: a first fragment, whose offset is 0
# and MF set, a later one that reads as TCP's, and a last one of 26 bytes, too short to hold a UDP
# check field. A build that takes a fragment for a whole packet writes a check into the first two and
# leaves the last without its header checksum. A TCP segment over 127.0.0.1 rewritten as a first
# fragment, which leaves CHECKSUM_PARTIAL, keeps its zeroed check field too, where a build that skips
# a fragment only when it would sum it writes the pseudo-header sum there. The hook drops every
# packet it takes; TCP resends it untouched, and the UDP send fails with EPERM, so the senders'
# errors are discarded.
#
# A luaskb that sums a length past the packet ends skb_checksum on BUG_ON and panics the host, and
# its check has no symbol or message of its own. The packets past their end are therefore sent
# only once the loaded luaskb left the packet whose length falls short of its header unchanged: a
# build without the check sums that one too, and survives it where csum_partial survives a negative
# length, since skb_checksum hands it whole to csum_partial and returns before its BUG_ON.
# csum_partial returns 0 for it on arm64 and riscv and sums 63 bytes of the segment on x86_64; on
# ppc64 and s390 it reads it as a huge length. The IPv6 cases skip where lo has no ::1.
#
# The priorities are outside 0..6, which only a process with CAP_NET_ADMIN or CAP_NET_RAW may set,
# so no other process on the host picks a case.
#
# Usage: sudo bash tests/skb/checksum.sh

SCRIPT="tests/skb/checksum"
PORT=5567
PAYLOAD=256              # PAYLOAD in checksum.lua
PRIORITY=$((0x12370000)) # PRIORITY in checksum.lua
FITS="fits4 fits6"
GATE="below4"
PAST="past4 past6 ext6 short4 ihl4"
ZERO="zero6"
RAW="raw6"
SEED="seed4 seed6"
FRAGMENT="first4 later4 last4 pend4"
CASES="$FITS $GATE $PAST $ZERO $RAW $SEED $FRAGMENT" # in the order of pending in checksum.lua
DSTOPTS="41:59:x0000010400000000" # IPPROTO_IPV6, IPV6_DSTOPTS: an 8-byte header holding one PadN
NOCHECK="1:11:1"                  # SOL_SOCKET, SO_NO_CHECK: the datagram leaves without a checksum
NOCHECK6="17:101:1"               # SOL_UDP, UDP_NO_CHECK6_TX: the same over IPv6
LO6='\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01' # ::1
# raw6's IPv6 header, then its UDP header from and to PORT (0x15bf), each length PAYLOAD + 8 (0x0108)
RAW6='\x60\x00\x00\x00\x01\x08\x11\x40'$LO6$LO6'\x15\xbf\x15\xbf\x01\x08\x00\x00'
NCASES=$(echo $CASES | wc -w)

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

LISTENER=""

cleanup() {
	lunatik stop "$SCRIPT" 2>/dev/null
	[ -n "$LISTENER" ] && kill "$LISTENER" 2>/dev/null
	pkill -f "TCP-LISTEN:$PORT," 2>/dev/null
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan $((NCASES + 1))

if ! command -v socat > /dev/null 2>&1; then
	for c in $CASES; do ktap_skip "checksum $c — socat unavailable"; done
	ktap_skip "no Lua errors, kernel warnings or oopses — socat unavailable"
	ktap_totals
	exit 0
fi

ipv6=1
ip -6 addr show dev lo 2>/dev/null | grep -q "inet6 ::1/" || ipv6=0

declare -A skip
sent=0

payload() { head -c "$PAYLOAD" /dev/zero | tr '\0' x; }
raw6() { printf "$RAW6%s" "$(payload)"; }

# send <case>...: a PAYLOAD-byte payload for each case named, at the case's priority, then the
# hook's lines for every packet sent so far
send() {
	local i=0 target packet
	for c in $CASES; do
		i=$((i + 1))
		case " $* " in *" $c "*) ;; *) continue ;; esac
		target="TCP4:127.0.0.1:$PORT"
		packet=payload
		case $c in *6)
			[ "$ipv6" = 1 ] || { skip[$c]="lo has no ::1"; continue; }
			target="UDP6:[::1]:$PORT" ;;
		esac
		case $c in
		fits4|short4|first4|later4|last4) target="UDP4:127.0.0.1:$PORT,setsockopt-int=$NOCHECK" ;;
		fits6|zero6) target="$target,setsockopt-int=$NOCHECK6" ;;
		ext6) target="$target,setsockopt=$DSTOPTS" ;;
		raw6) target="IP6-SENDTO:[::1]:255"; packet=raw6 ;;
		esac
		$packet | timeout 5 socat -u - "$target,priority=$((PRIORITY + i))" 2>/dev/null
		sent=$((sent + 1))
	done
	TRIES=100 awaited dmesg_reaches "skb checksum: " "$sent"
}

mark_dmesg
run_script --context=softirq "$SCRIPT"

socat -u "TCP-LISTEN:$PORT,reuseaddr,fork" OPEN:/dev/null &
LISTENER=$!
TRIES=20 awaited listens -t "$PORT"

send $FITS $GATE $ZERO $RAW $SEED $FRAGMENT
if dmesg_since | grep -q "skb checksum: $GATE ok"; then
	send $PAST
else
	for c in $PAST; do
		skip[$c]="$GATE did not come back unchanged, so a length past the packet may panic the host"
	done
fi

lunatik stop "$SCRIPT"
out=$(dmesg_since)

for c in $CASES; do
	if [ -n "${skip[$c]}" ]; then
		ktap_skip "checksum $c — ${skip[$c]}"
	elif echo "$out" | grep -q "skb checksum: $c ok"; then
		ktap_pass "checksum $c"
	else
		ktap_fail "checksum $c"
		comment "$(echo "$out" | grep "skb checksum: $c" || echo "no hook output")"
	fi
done

check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"
ktap_totals

