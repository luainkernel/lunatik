#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ashwani Kumar Kamal <ashwanikamal.im421@gmail.com>
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests the TC dispatch path by loading a TC/eBPF program with `tc` and
# attaching it to the egress of a veth pair whose peer sits in a network
# namespace, so a ping from the namespace traverses the hook regardless
# of the host setup.
#
# Before the first case, with no program on the veth, the namespace pings the host
# until one is answered or 5 s pass. A host that answers none fails the suite there,
# with its ICMP echo counters before and after the ping, the route a reply would
# take, the nft ruleset and the running scripts printed as comments: a ping case
# that fails after this ping is answered points at the tc path, not at the host.
#
# The non-linear case sends a TCP segment from the host to a listener in the
# namespace instead: tcp_sendmsg keeps the payload in page fragments, so the skb
# the classifier sees is non-linear. The program hands it to bpf_luatc_run, where
# skb:data() reads the whole packet from a copy: its length is the skb's, the last
# payload byte, two reads across the payload's start and getstring of the whole
# packet read what the sender wrote, the view's checksum is a flat copy's of the same bytes,
# the "net" and "mac" views read the same bytes from their headers to the packet's end, a read
# past it raises "out of bounds" and setbyte, setstring and resize raise "read only",
# while copy(), resize() and checksum() raise "skb is not linear". The program then
# pulls the whole segment with bpf_skb_pull_data and hands it again, where the view the
# first callback kept reads nothing and the callback writes the view of the linear skb,
# reads, copies and shrinks the whole packet and drops it. Before the program returns that
# verdict it hands the skb two more times, with data_end - data read again for each, which must be
# the packet's length: on the first, after the shrink, the callback grows the packet back, and the
# second follows that grow. A build whose resize leaves data_end where it was hands the length
# from before the resize. TCP sends the segment again, non-linear as it was and under another IP
# ID, and data() reads that segment from a copy of its own: a build whose skb keeps the first
# callback's copy reads the first segment's bytes there. The sender's SO_PRIORITY picks the
# segment, a value outside 0..6, which only a process with CAP_NET_ADMIN or CAP_NET_RAW may set.
# The case skips without socat.
#
# The detach callback detaches on the first echo reply, then holds its context only
# in a weak table, drops its parameter and collects: the dispatcher clears that
# context after the callback returns, so the collection must leave it, and the
# callback reports a failure when the weak table lost it. Its verdict drops the
# first ping, and the second passes with the kfunc logging no callback attached.
#
# The kept case puts its program on the ingress of the host's veth end, where the callback keeps
# its context when it sees the echo request of the ping and lets the frame through, which then
# reaches the netfilter hook the script registers on LOCAL_IN, outside the callback: there ctx:skb()
# and ctx:argument() must each raise "ctx is not set". The hook alone reports the pass, so the case
# fails when the echo request never reaches it. On egress no hook would follow the callback: the
# echo reply is past the last one it meets.
#
# The reattach script also runs without a program, with a kprobe on luadata_release
# counting the data objects freed: its body attaches twice and collects twice, and
# the context the second attach replaces frees its skb's three views and its argument,
# four data objects; a build whose skb leaves its views registered frees one. The
# case skips where the kprobe cannot be placed.
#
# The checksum case sends a UDP datagram from the host to the namespace, picked by its sender's
# SO_PRIORITY, a value outside 0..6. Its frame reaches the classifier with skb->data at the MAC
# header, 14 bytes before the IPv4 one. The callback zeroes the IP and UDP checks, calls
# skb:checksum() and reads both back through skb:data("net"): the IP header sums to 0 and the
# datagram verifies against its pseudo-header. A build that sums the segment from the IP header's
# length counted from skb->data sums 14 bytes too early and fails it. The datagram leaves without a
# checksum (SO_NO_CHECK), so it is CHECKSUM_NONE, as checksum.sh's short datagram is. A second
# datagram, picked by another priority and sized to the veth's MTU, leaves in three fragments, which
# ip_fragment splits after POST_ROUTING, so the classifier sees each: the first holds the UDP header
# and the check the host summed over the whole datagram, the middle one a whole fragment of payload,
# and the last one 4 bytes of it, fewer than a UDP header. The callback zeroes each fragment's IP
# check and calls skb:checksum(): the IPv4 header sums to 0 and the bytes past it read as before. A
# build that sums a fragment as a datagram writes the first one's check from its own bytes and writes
# a check into the middle one's payload, and one that refuses a fragment too short for a UDP check
# leaves the last one's IP check 0. The case skips without socat.
#
# The copy case sends four pings, and copy.lua takes a step on each echo reply: on the
# first the callback keeps a copy, which names the device the hook's skb does; on the
# second that copy has no ifindex(), its forward() raises "skb has no device" and its
# data() reads the first echo reply. On the third it keeps another copy, calls tc.detach(),
# attaches a second callback and collects: the detach unregisters the hook's skb, so the
# collection finalizes it while the copy holds its object, as a weak table shows. The
# fourth reaches the second callback, where that copy has no device either. A build whose
# copies read the hook's device in a later callback fails at the second echo reply; the
# device such a copy reads is the veth, which outlives the script.
#
# The macsec case puts the program on the egress of a netdevsim port that a MACsec SecY
# offloads to, set up as the kernel's own rtnetlink selftest sets one, and sends a ping
# through the SecY and one out of the port itself, each to an address a permanent
# neighbor entry resolves. The SecY hands its frame to the port with its metadata dst,
# the one mlx5 encrypts from; netdevsim encrypts nothing, so the case reads forward() and
# not the wire: a copy's raises "copy would leave unencrypted" there, while a copy of the
# port's own frame goes out. A build whose forward() reads no metadata dst sends the first
# copy. It skips without netdevsim or its MACsec offload.
#
# The resend case's callback forwards the echo reply to a ping from the namespace, flips its ICMP
# type through the view it read the reply by and drops it, so only the frame forward() sent reaches
# the peer, and the ping is answered only if that frame left with the type it had. The copy goes
# out of the same egress, where the program's second bpf_luatc_run finds the runtime held, for which
# lunatik_run returns -EDEADLK, and the program lets it through only on exactly -1. A build whose
# forward() sends a clone, which shares the head the callback writes and which the veth hands to the
# peer's backlog unread, fails the ping, and so does one whose kfunc answers the errno as it came.
#
# The shared case puts its program on the ingress of the host's veth end, where a packet socket a
# second script holds open on that end takes a clone of each frame before the classifier, so the
# echo request of a ping from the namespace reaches the callback with a head the clone shares:
# skb:data() returns a view that reads it and whose setters raise "read only", and skb:resize() and
# skb:checksum() raise "skb is not writable". Each call writes, if at all, the bytes the frame holds,
# so a build that writes into the shared head fails the case without changing a frame.
#
# The teardown case puts the copy program on the egress of a veth end in a namespace of its own
# whose conntrack an nft rule engages, where copy.lua's first step keeps a copy of the echo reply
# to a ping from the host, deletes that namespace, then a second one, and reads that the second's
# veth end goes while the script still holds the copy. A namespace's teardown runs on one
# workqueue, and conntrack's loops while an entry of it is held, so a build whose copy keeps the
# reply's conntrack entry holds the second deletion until the script stops, which collects the
# copy and lets both go. It skips without nft or conntrack.
#
# The route case probes luaskb_copy's entry and return and dst_release, and counts the routes
# released on a CPU between a copy's entry and its return: copy.lua's first step keeps a copy of
# one echo reply, whose route the copy drops as it is made, one release. A build whose copy keeps
# the route releases none there. It skips where the probes cannot be placed.
#
# The verdict cases send one ping each, whose payload size picks what the callback
# of verdict.lua answers to the echo reply: nothing, a value that is not a number, an
# action as a string, a number past the TC actions, one below them, one whose low 32
# bits are SHOT, or a raise. Each makes bpf_luatc_run return -1, on which the program
# lets the reply out and returns anything else as it came, so a value the kfunc let
# through reaches the kernel; the five that are not an action log "invalid action",
# which no other case logs, and each case reads back the line its callback printed.
#
# The null case's program looks up a map that holds nothing and passes on the NULL it got, untested,
# with the size of the map's value: the program loads, and the callback finds an empty argument. A
# build whose kfunc keeps the size hands Lua eight bytes at address 0, so the callback reads the
# argument's length and none of its bytes.
#
# The compiled cases attach no C program: `lunatik run --dev=` loads the object `make install`
# compiled from compiled_pass.bpf.lua or compiled_drop.bpf.lua on tcx egress, with no kernel
# script and no callback, so the verdict is read off the ping and the program off the device.
# They skip where the CLI's loader is built against a libbpf older than tcx, which it names.
#
# The reload case keeps the pass program attached across `lunatik reload`: the
# program holds luatc loaded while lunatik_run unloads and loads again with a new
# _ENV. A ping before the reload has the kfunc find the pass script, and the one
# after it reaches the callback of the script run again only through the new
# _ENV.runtimes; a kfunc that kept the table it first found looks the key up in the
# one the runner emptied, and the callback never runs. The case runs last, since
# the reload replaces every module nothing holds.
#
# The ifname case attaches the pass program on the peer's egress, in the namespace, so the skb the
# callback reads holds a device of a namespace other than the initial one: on the echo reply to a
# ping from the host, the line pass.lua prints carries skb:ifname() and skb:ifindex(), the name and
# the index the peer carries there, where a lookup in the initial namespace finds no such device.
# The case skips without nsenter, which runs tc in the namespace.
#
# Usage: sudo bash tests/tc/test_tc.sh

MODULE="luatc"
IFACE="lunatik0"
PEER="lunatik1"
NETNS="lunatik_tc"
HOST="10.198.0.1"
MAC="02:00:00:00:c6:01" # given at creation: a host process, as udev, may replace a random address
TARGET="10.198.0.2"
PIN="/sys/fs/bpf/lunatik_tc"
PORT=5569
PAYLOAD=1024             # PAYLOAD in nonlinear.lua
FILL="X"                 # FILL in nonlinear.lua
PRIORITY=$((0x13690000)) # PRIORITY in nonlinear.lua
READ="tc nonlinear: data reads a non-linear skb whole, from a copy and read only, which its callback's end clears"
REFUSED="tc nonlinear: copy, resize and checksum refuse a non-linear skb"
PULLED="tc nonlinear: a pulled skb is written, read, copied and resized whole, and data_end follows each resize"
COPIED="tc copy: a copy kept past its callback has no device, forward() raises and its bytes read"
DETACHED="tc copy: a copy made before tc.detach() and a collection in its callback loses its device as it returns"
COPY_REPLIES=4 # the echo replies copy.lua takes a step on
REPLACED="tc reattach: the replaced context frees its skb's views and its argument"
FREED="lunatik_tc/luadata_release"
REPLACED_OBJECTS=4 # the replaced context's three views and its argument
PREFIX="tc verdict: "
INVALID="$MODULE: invalid action"
RAISED="${PREFIX}raised"
NULLED="tc null: a NULL argument reaches the callback empty, whatever its size"
RELOADED="tc reload: the callback runs after lunatik_run reloads under an attached program"
NOTCX="tcx needs libbpf 1.3.0"
IFNAME="tc ifname: the callback reads the name and the index of a device of another namespace"
RESENT="tc resend: forward() sends a frame the callback's later write through its view does not reach"
SHARED="tc shared: a frame whose head a clone shares reads through a read only view, and resize and checksum refuse it"
MACSEC="tc macsec: a copy's forward() refuses a frame its device encrypts by MACsec offload, and sends one it does not"
NSIM_ID=1321
MACSEC_DEV="lunatikmacsec0"
SECURED="10.199.9"   # the subnet macsec.lua's secured cell reads
PLAIN="10.199.10"    # the subnet macsec.lua's plain cell reads
TEARDOWN="tc teardown: a copy kept from a namespace's conntrack holds no later namespace's deletion"
CT_NS1="lunatik_tcct1"
CT_NS2="lunatik_tcct2"
CT_HOST1="lunatikct1"
CT_HOST2="lunatikct2"
CT_PEER="lunatikctp"
CT_NET="10.199.11"
CT_BOUND=100 # tenths of a second the second namespace's veth end has to go in
CHECKSUMMED="tc checksum: a UDP datagram is summed from the IPv4 header past the frame's MAC header"
FRAGMENTS="tc checksum: an IPv4 fragment gets its header checksum alone"
CSUM_PAYLOAD=256
CSUM_PRIORITY=$((0x17020000)) # PRIORITY in checksum.lua
FRAG_PRIORITY=$((0x17020001)) # FRAGMENTED in checksum.lua
FRAG_TAIL=4                   # the last fragment's bytes, fewer than the UDP header's 8
NOCHECK="1:11:1"              # SOL_SOCKET, SO_NO_CHECK: the datagram leaves without a checksum
ROUTED="tc route: a copy drops the route the echo reply carries as it is made"
ROUTE_GROUP="lunatik_tcdst"

# the verdict cases: the payload sizes verdict.lua reads, the case each picks, what it logs
VERDICT_PAYLOADS=(101 102 103 104 105 106 107)
VERDICT_CASES=(none boolean string range wrap raise below)
VERDICT_LOGS=("" "$INVALID" "$INVALID" "$INVALID" "$INVALID" "$RAISED" "$INVALID")
VERDICT_TITLES=(
	"tc verdict: a callback that returns nothing leaves the verdict to the program"
	"tc verdict: a value that is not a number is refused and logged"
	"tc verdict: an action as a string is refused and logged"
	"tc verdict: a number past the TC actions is refused and logged"
	"tc verdict: a number whose low 32 bits are SHOT is refused and logged"
	"tc verdict: a callback that raises leaves the verdict to the program"
	"tc verdict: a number below the TC actions is refused and logged"
)

DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"

# load with bpftool (current libbpf) and attach the pinned program, so the suite
# does not depend on the distribution's iproute2 being new enough to load it:
# tc_load <object> [<device> <tc> <direction>] attaches it on the egress of IFACE, or of the
# device given through the command given in place of tc, in the direction given, and tc_unload
# [<device> <tc> <direction>] detaches it there
tc_load()
{
	local dev="${2:-$IFACE}" tc="${3:-tc}" direction="${4:-egress}"
	$tc qdisc add dev "$dev" clsact 2>/dev/null
	bpftool prog load "$DIR/$1" "$PIN" 2>/dev/null &&
		$tc filter add dev "$dev" "$direction" bpf da object-pinned "$PIN"
}

tc_unload()
{
	local dev="${1:-$IFACE}" tc="${2:-tc}" direction="${3:-egress}"
	$tc filter del dev "$dev" "$direction" 2>/dev/null
	rm -f "$PIN"
}

# tc in the namespace, where the peer is: nsenter keeps the /sys/fs/bpf the program is
# pinned on, which `ip netns exec` hides under a sysfs of its own
peer_tc() { nsenter --net="/run/netns/$NETNS" tc "$@"; }

# tc in the teardown case's first namespace, as peer_tc is in the suite's
ct_tc() { nsenter --net="/run/netns/$CT_NS1" tc "$@"; }
peer_listens() { ip netns exec "$NETNS" ss -Hltn "sport = :$PORT" | grep -q .; }
exited() { ! kill -0 "$1" 2>/dev/null; }

# the route case's probes, in a tracing instance named for their group: route_probe arms them,
# route_unprobe takes them down, and copy_releases counts the dst_release lines that fall on a
# CPU between a luaskb_copy entry and its return
route_probe() {
	kprobe_place "$ROUTE_GROUP/copy" luaskb_copy && kprobe_place "$ROUTE_GROUP/copied" luaskb_copy r &&
		kprobe_place "$ROUTE_GROUP/release" dst_release
}
route_unprobe() { local event; for event in copy copied release; do kprobe_remove "$ROUTE_GROUP/$event"; done; }
copy_releases() {
	awk 'match($0, /\[[0-9]+\]/) { cpu = substr($0, RSTART, RLENGTH) }
		/ copy: / { inside[cpu] = 1 } / copied: / { inside[cpu] = 0 }
		/ release: / && inside[cpu] { n++ } END { print n + 0 }' "$TRACING/instances/$ROUTE_GROUP/trace"
}

# the host's echo requests in and replies out, read by name: the Icmp: columns vary by release
echoes() {
	awk '$1 == "Icmp:" { if (!seen++) split($0, name); else for (i = 2; i <= NF; i++)
		if (name[i] == "InEchos" || name[i] == "OutEchoReps") { printf "%s%s %s", sep, name[i], $i; sep = " " } }
		END { print "" }' /proc/net/snmp
}

ktap_header
ktap_plan 33

skip_all()
{
	echo "# SKIP: $1"
	ktap_skip "tc pass: verdict enforced, packet and argument content verified, priority and mark read back"
	ktap_skip "tc drop: verdict enforced correctly"
	ktap_skip "$REPLACED"
	ktap_skip "tc reattach: re-attach installs the last callback"
	ktap_skip "tc detach: callback stops firing and traffic resumes"
	ktap_skip "tc kept: a ctx kept past its callback raises from both methods"
	ktap_skip "tc attach: refuses a sleepable runtime"
	ktap_skip "tc zero-key: a zero-sized key is rejected without a crash"
	ktap_skip "tc data: \"net\" starts at the IP header, and the views end at the frame's tail"
	ktap_skip "$READ"
	ktap_skip "$REFUSED"
	ktap_skip "$PULLED"
	ktap_skip "$CHECKSUMMED"
	ktap_skip "$FRAGMENTS"
	ktap_skip "$COPIED"
	ktap_skip "$DETACHED"
	ktap_skip "$RESENT"
	ktap_skip "$SHARED"
	ktap_skip "$MACSEC"
	ktap_skip "$TEARDOWN"
	ktap_skip "$ROUTED"
	ktap_skip "$NULLED"
	ktap_skip "tc compiled pass: a compiled program lets the ping through"
	ktap_skip "tc compiled drop: a compiled program blocks the ping"
	for title in "${VERDICT_TITLES[@]}"; do
		ktap_skip "$title"
	done
	ktap_skip "$IFNAME"
	ktap_skip "$RELOADED"
	ktap_totals
	exit 0
}

cat /sys/module/$MODULE/refcnt > /dev/null 2>&1 || skip_all "$MODULE not loaded"
[ -f /sys/kernel/btf/$MODULE ] || skip_all "$MODULE built without BTF (make btf_install, rebuild)"
command -v bpftool > /dev/null 2>&1 || skip_all "bpftool not available"
command -v clang > /dev/null 2>&1 || skip_all "clang not available"
command -v tc > /dev/null 2>&1 || skip_all "tc not available"

cleanup()
{
	tc_unload
	tc qdisc del dev "$IFACE" clsact 2>/dev/null
	lunatik stop tests/tc/pass > /dev/null 2>&1
	lunatik stop tests/tc/drop > /dev/null 2>&1
	lunatik stop tests/tc/reattach > /dev/null 2>&1
	lunatik stop tests/tc/detach > /dev/null 2>&1
	lunatik stop tests/tc/kept > /dev/null 2>&1
	lunatik stop tests/tc/attach_sleepable > /dev/null 2>&1
	lunatik stop tests/tc/data > /dev/null 2>&1
	lunatik stop tests/tc/nonlinear > /dev/null 2>&1
	lunatik stop tests/tc/checksum > /dev/null 2>&1
	lunatik stop tests/tc/copy > /dev/null 2>&1
	lunatik stop tests/tc/macsec > /dev/null 2>&1
	lunatik stop tests/tc/resend > /dev/null 2>&1
	lunatik stop tests/tc/shared > /dev/null 2>&1
	lunatik stop tests/tc/shared_tap > /dev/null 2>&1
	lunatik stop tests/tc/verdict > /dev/null 2>&1
	lunatik stop tests/tc/null > /dev/null 2>&1
	lunatik stop tests/tc/compiled_pass > /dev/null 2>&1
	lunatik stop tests/tc/compiled_drop > /dev/null 2>&1
	pkill -f "TCP-LISTEN:$PORT," 2>/dev/null
	ip netns del "$NETNS" 2>/dev/null
	ip link del "$IFACE" 2>/dev/null
	ip link del "$MACSEC_DEV" 2>/dev/null
	nsim_del "$NSIM_ID"
	ip netns del "$CT_NS1" 2>/dev/null
	ip netns del "$CT_NS2" 2>/dev/null
	kprobe_remove "$FREED"
	route_unprobe
}

trap cleanup EXIT
cleanup

make -C "$DIR" || { ktap_fail "failed to build TC program"; ktap_totals; exit 1; }

ip netns add "$NETNS"
ip link add "$IFACE" address "$MAC" type veth peer name "$PEER"
ip link set "$PEER" netns "$NETNS"
ip addr add "$HOST/24" dev "$IFACE"
ip link set "$IFACE" up
ip netns exec "$NETNS" ip addr add "$TARGET"/24 dev "$PEER"
ip netns exec "$NETNS" ip link set "$PEER" up

# pin the neighbor entries so ARP never competes with ICMP for the verdict
PEER_MAC=$(ip netns exec "$NETNS" cat /sys/class/net/$PEER/address)
ip neigh replace "$TARGET" lladdr "$PEER_MAC" dev "$IFACE" nud permanent
ip netns exec "$NETNS" ip neigh replace "$HOST" lladdr "$MAC" dev "$PEER" nud permanent

ECHOES=$(echoes)
ip netns exec "$NETNS" ping -c 1 -w 5 "$HOST" > /dev/null 2>&1 || {
	ktap_fail "tc setup: the host does not answer a ping from $NETNS"
	comment "before the ping: $ECHOES"
	comment "after it: $(echoes)"
	comment "$(ip route get "$TARGET" from "$HOST" 2>&1)"
	comment "$(nft list ruleset 2>&1)"
	comment "$(lunatik list 2>&1)"
	ktap_totals
	exit 1
}

run_case()
{
	local obj="$1" script="$2" expect_reachable="$3" label="$4" title="$5"
	shift 5

	tc_load "$obj" "$IFACE" tc "$DIRECTION" ||
		{ ktap_fail "$label: failed to load/attach TC program"; return 1; }

	mark_dmesg
	run_script "$@" "tests/tc/$script"

	# the classifier sees the host's echo reply on egress, or the echo request with DIRECTION=ingress
	ip netns exec "$NETNS" ping -c 1 -W 2 "$HOST" > /dev/null 2>&1
	local reached=$?

	tc_unload "$IFACE" tc "$DIRECTION"
	lunatik stop "tests/tc/${script%.lua}" > /dev/null 2>&1

	check_dmesg || { ktap_fail "$label: script raised an error"; return 1; }
	dmesg_since | grep -qF "no callback attached" && { ktap_fail "$label: a callback was reported missing"; return 1; }
	dmesg_since | grep -qF "$label test fail" && { ktap_fail "$label: callback reported a failure"; return 1; }
	dmesg_since | grep -qF "$label test pass" || { ktap_fail "$label: verdict callback did not run"; return 1; }

	if [ "$expect_reachable" = "yes" ] && [ "$reached" -ne 0 ]; then
		ktap_fail "$label: expected PASS but ping was blocked"; return 1
	fi
	if [ "$expect_reachable" = "no" ] && [ "$reached" -eq 0 ]; then
		ktap_fail "$label: expected DROP but ping got through"; return 1
	fi

	ktap_pass "$title"
}

detach_case()
{
	tc_load tc_detach.bpf.o ||
		{ ktap_fail "tc detach: failed to load/attach TC program"; return 1; }

	mark_dmesg
	run_script --context=softirq "tests/tc/detach"

	ip netns exec "$NETNS" ping -c 1 -W 2 "$HOST" > /dev/null 2>&1
	local dropped=$?
	ip netns exec "$NETNS" ping -c 1 -W 2 "$HOST" > /dev/null 2>&1
	local resumed=$?

	tc_unload
	lunatik stop tests/tc/detach > /dev/null 2>&1

	check_dmesg || { ktap_fail "tc detach: script raised an error"; return 1; }
	dmesg_since | grep -qF "tc detach test fail" && { ktap_fail "tc detach: the context was collected inside its callback"; return 1; }
	[ "$dropped" -ne 0 ] || { ktap_fail "tc detach: the first ping should have been dropped"; return 1; }
	[ "$resumed" -eq 0 ] || { ktap_fail "tc detach: traffic did not resume after detach"; return 1; }
	dmesg_since | grep -qF "tc detach test pass" || { ktap_fail "tc detach: callback did not run"; return 1; }
	dmesg_since | grep -qF "no callback attached" || { ktap_fail "tc detach: the kfunc did not report the missing callback"; return 1; }
	ktap_pass "tc detach: callback stops firing and traffic resumes"
}

replaced_case()
{
	local before freed
	kprobe_place "$FREED" luadata_release ||
		{ echo "# SKIP: couldn't place a kprobe on luadata_release"; ktap_skip "$REPLACED"; return 0; }

	before=$(kprobe_hits "$FREED")
	mark_dmesg
	run_script --context=softirq "tests/tc/reattach"
	freed=$(( $(kprobe_hits "$FREED") - before ))

	lunatik stop tests/tc/reattach > /dev/null 2>&1
	kprobe_remove "$FREED"

	check_dmesg || { ktap_fail "$REPLACED: script raised an error"; return 1; }
	[ "$freed" -eq "$REPLACED_OBJECTS" ] || { ktap_fail "$REPLACED: $freed of its $REPLACED_OBJECTS data objects freed"; return 1; }
	ktap_pass "$REPLACED"
}

zerokey_case()
{
	tc_load tc_zerokey.bpf.o ||
		{ ktap_fail "tc zero-key: failed to load/attach TC program"; return 1; }

	mark_dmesg
	ip netns exec "$NETNS" ping -c 1 -W 2 "$HOST" > /dev/null 2>&1
	local reached=$?

	tc_unload

	# the program drops on rejection, so a working guard blocks the ping: reachable means
	# the kfunc was never exercised, a clean dmesg alone would be a false pass
	check_dmesg || { ktap_fail "tc zero-key: the kfunc crashed on a zero-sized key"; return 1; }
	[ "$reached" -ne 0 ] || { ktap_fail "tc zero-key: ping passed, the kfunc did not run"; return 1; }
	ktap_pass "tc zero-key: a zero-sized key is rejected without a crash"
}

# cells_verdict <script> <title> <cell>...: tests/tc/<script> reported each cell, and none of them FAIL
cells_verdict()
{
	local script="$1" title="$2" cell lines
	shift 2
	for cell in "$@"; do
		lines=$(dmesg_since | grep -F "tc $script: $cell ")
		if [ -z "$lines" ] || echo "$lines" | grep -q " FAIL "; then
			ktap_fail "$title"
			comment "${lines:-no $cell report}"
			return 1
		fi
	done
	ktap_pass "$title"
}

nonlinear_case()
{
	if ! command -v socat > /dev/null 2>&1; then
		echo "# SKIP: socat not available"
		ktap_skip "$READ"
		ktap_skip "$REFUSED"
		ktap_skip "$PULLED"
		return 0
	fi

	tc_load tc_nonlinear.bpf.o ||
		{ ktap_fail "$READ: failed to load/attach TC program"; ktap_fail "$REFUSED"; ktap_fail "$PULLED"; return 1; }

	mark_dmesg
	run_script --context=softirq "tests/tc/nonlinear"

	ip netns exec "$NETNS" socat -u "TCP-LISTEN:$PORT,reuseaddr" OPEN:/dev/null &
	local listener=$!
	TRIES=20 awaited peer_listens
	head -c "$PAYLOAD" /dev/zero | tr '\0' "$FILL" |
		timeout 5 socat -u - "TCP:$TARGET:$PORT,priority=$PRIORITY" 2>/dev/null
	TRIES=100 awaited dmesg_reaches "tc nonlinear: grown " 1
	TRIES=100 awaited exited "$listener" # the listener exits once TCP delivered the dropped segment again

	tc_unload
	lunatik stop tests/tc/nonlinear > /dev/null 2>&1
	kill "$listener" 2>/dev/null

	check_dmesg || { ktap_fail "$READ"; ktap_fail "$REFUSED"; ktap_fail "$PULLED"; return 1; }
	cells_verdict nonlinear "$READ" data string sum layers readonly cleared recopied
	cells_verdict nonlinear "$REFUSED" copy resize checksum
	cells_verdict nonlinear "$PULLED" writable pulled shrunk grown
}

checksum_case()
{
	# the payload of a fragment ip_fragment cuts at the veth's MTU, a multiple of 8 past the IP header
	local frag=$(( ($(cat "/sys/class/net/$IFACE/mtu") - 20) & ~7 ))
	command -v socat > /dev/null 2>&1 ||
		{ echo "# SKIP: socat not available"; ktap_skip "$CHECKSUMMED"; ktap_skip "$FRAGMENTS"; return 0; }
	tc_load tc_checksum.bpf.o ||
		{ ktap_fail "$CHECKSUMMED: failed to load/attach TC program"; ktap_fail "$FRAGMENTS"; return 1; }

	mark_dmesg
	run_script --context=softirq "tests/tc/checksum"
	head -c "$CSUM_PAYLOAD" /dev/zero | tr '\0' x |
		timeout 5 socat -u - "UDP:$TARGET:$PORT,priority=$CSUM_PRIORITY,setsockopt-int=$NOCHECK" 2>/dev/null
	head -c $((2 * frag - 8 + FRAG_TAIL)) /dev/zero | tr '\0' x |
		timeout 5 socat -u - "UDP:$TARGET:$PORT,priority=$FRAG_PRIORITY" 2>/dev/null
	TRIES=100 awaited dmesg_reaches "tc checksum: " 4

	tc_unload
	lunatik stop tests/tc/checksum > /dev/null 2>&1

	check_dmesg || { ktap_fail "$CHECKSUMMED"; ktap_fail "$FRAGMENTS"; return 1; }
	cells_verdict checksum "$CHECKSUMMED" summed
	cells_verdict checksum "$FRAGMENTS" first middle last
}

copy_case()
{
	tc_load tc_copy.bpf.o ||
		{ ktap_fail "$COPIED: failed to load/attach TC program"; ktap_fail "$DETACHED"; return 1; }

	mark_dmesg
	run_script --context=softirq "tests/tc/copy"
	for _ in $(seq "$COPY_REPLIES"); do
		ip netns exec "$NETNS" ping -c 1 -W 2 "$HOST" > /dev/null 2>&1
	done

	tc_unload
	lunatik stop tests/tc/copy > /dev/null 2>&1

	check_dmesg || { ktap_fail "$COPIED"; ktap_fail "$DETACHED"; return 1; }
	cells_verdict copy "$COPIED" inside past
	cells_verdict copy "$DETACHED" detach detached
}

shared_case()
{
	tc_load tc_shared.bpf.o "$IFACE" tc ingress ||
		{ tc_unload "$IFACE" tc ingress; ktap_fail "$SHARED: failed to load/attach TC program"; return 1; }

	mark_dmesg
	run_script "tests/tc/shared_tap"
	run_script --context=softirq "tests/tc/shared"
	ip netns exec "$NETNS" ping -c 1 -W 2 "$HOST" > /dev/null 2>&1

	tc_unload "$IFACE" tc ingress
	lunatik stop tests/tc/shared > /dev/null 2>&1
	lunatik stop tests/tc/shared_tap > /dev/null 2>&1

	check_dmesg || { ktap_fail "$SHARED"; return 1; }
	cells_verdict shared "$SHARED" data resize checksum
}

macsec_case()
{
	local port
	nsim_add "$NSIM_ID" || { echo "# SKIP: no netdevsim"; ktap_skip "$MACSEC"; return 0; }
	port=$(nsim_port "$NSIM_ID")
	ip link set "$port" up
	ip link add link "$port" "$MACSEC_DEV" type macsec port 4 offload mac 2>/dev/null ||
		{ echo "# SKIP: $port offloads no MACsec"; ktap_skip "$MACSEC"; return 0; }
	ip macsec add "$MACSEC_DEV" tx sa 0 pn 1 on key 01 12345678901234567890123456789012
	ip addr add "$SECURED.1/24" dev "$MACSEC_DEV"
	ip link set "$MACSEC_DEV" up
	ip neigh replace "$SECURED.2" lladdr 02:00:00:00:09:02 dev "$MACSEC_DEV" nud permanent
	ip addr add "$PLAIN.1/24" dev "$port"
	ip neigh replace "$PLAIN.2" lladdr 02:00:00:00:0a:02 dev "$port" nud permanent
	tc_load tc_macsec.bpf.o "$port" ||
		{ tc_unload "$port"; ktap_fail "$MACSEC: failed to load/attach TC program"; return 1; }

	mark_dmesg
	run_script --context=softirq "tests/tc/macsec"
	ping -c 1 -W 1 -I "$MACSEC_DEV" "$SECURED.2" > /dev/null 2>&1
	ping -c 1 -W 1 -I "$port" "$PLAIN.2" > /dev/null 2>&1

	tc_unload "$port"
	lunatik stop tests/tc/macsec > /dev/null 2>&1

	check_dmesg || { ktap_fail "$MACSEC"; return 1; }
	cells_verdict macsec "$MACSEC" secured plain
}

teardown_case()
{
	ip netns add "$CT_NS1"
	ip netns add "$CT_NS2"
	ip link add "$CT_HOST1" type veth peer name "$CT_PEER" netns "$CT_NS1"
	ip link add "$CT_HOST2" type veth peer name "$CT_PEER" netns "$CT_NS2"
	ip addr add "$CT_NET.1/30" dev "$CT_HOST1"
	ip link set "$CT_HOST1" up
	ip link set "$CT_HOST2" up
	ip -n "$CT_NS1" addr add "$CT_NET.2/30" dev "$CT_PEER"
	ip -n "$CT_NS1" link set "$CT_PEER" up
	ip -n "$CT_NS2" link set "$CT_PEER" up
	{ ip netns exec "$CT_NS1" nft add table ip lunatik_tcct &&
		ip netns exec "$CT_NS1" nft add chain ip lunatik_tcct out '{ type filter hook output priority 0 ; }' &&
		ip netns exec "$CT_NS1" nft add rule ip lunatik_tcct out ct state new,established counter; } 2>/dev/null ||
		{ echo "# SKIP: no nft or conntrack"; ktap_skip "$TEARDOWN"; return 0; }
	tc_load tc_copy.bpf.o "$CT_PEER" ct_tc ||
		{ tc_unload "$CT_PEER" ct_tc; ktap_fail "$TEARDOWN: failed to load/attach TC program"; return 1; }

	mark_dmesg
	run_script --context=softirq "tests/tc/copy"
	# a request a second until one is answered: the host's network management can take the first
	# on a veth that just came up
	ping -c 1 -w 5 "$CT_NET.2" > /dev/null 2>&1
	tc_unload "$CT_PEER" ct_tc
	dmesg_since | grep -q "tc copy: inside" ||
		{ lunatik stop tests/tc/copy > /dev/null 2>&1; ktap_fail "$TEARDOWN: the callback kept no copy"; return 1; }

	ip netns del "$CT_NS1"
	awaited gone "$CT_HOST1" ||
		{ lunatik stop tests/tc/copy > /dev/null 2>&1; ktap_fail "$TEARDOWN: $CT_NS1 kept its devices"; return 1; }
	ip netns del "$CT_NS2"
	TRIES=$CT_BOUND awaited gone "$CT_HOST2" ||
		{ lunatik stop tests/tc/copy > /dev/null 2>&1
		ktap_fail "$TEARDOWN: deleting $CT_NS2 waited over $((CT_BOUND / 10)) s with the copy kept"; return 1; }
	lunatik stop tests/tc/copy > /dev/null 2>&1

	check_dmesg || { ktap_fail "$TEARDOWN"; return 1; }
	ktap_pass "$TEARDOWN"
}

route_case()
{
	local released
	route_probe || { route_unprobe; echo "# SKIP: couldn't probe luaskb_copy and dst_release"; ktap_skip "$ROUTED"; return 0; }
	tc_load tc_copy.bpf.o ||
		{ tc_unload; route_unprobe; ktap_fail "$ROUTED: failed to load/attach TC program"; return 1; }

	mark_dmesg
	run_script --context=softirq "tests/tc/copy"
	ip netns exec "$NETNS" ping -c 1 -W 2 "$HOST" > /dev/null 2>&1
	released=$(copy_releases)

	tc_unload
	lunatik stop tests/tc/copy > /dev/null 2>&1
	route_unprobe

	check_dmesg || { ktap_fail "$ROUTED"; return 1; }
	dmesg_since | grep -q "tc copy: inside" || { ktap_fail "$ROUTED: no copy was kept"; return 1; }
	[ "$released" -eq 1 ] || { ktap_fail "$ROUTED: making the copy released $released routes, not one"; return 1; }
	ktap_pass "$ROUTED"
}

verdict_fail()
{
	local title
	for title in "${VERDICT_TITLES[@]}"; do
		ktap_fail "$title: $1"
	done
}

# verdict_check <i> <reached> <log>: the callback of case i ran, the ping passed, and it logged what it should
verdict_check()
{
	local case="${VERDICT_CASES[$1]}" expected="${VERDICT_LOGS[$1]}" title="${VERDICT_TITLES[$1]}"

	grep -qE "${PREFIX}${case}\$" <<< "$3" || { ktap_fail "$title: the callback did not run"; return; }
	grep -qE "$KTAP_ERRORS" <<< "$3" && { ktap_fail "$title: script raised an error"; return; }
	[ "$2" -eq 0 ] || { ktap_fail "$title: the ping was dropped"; return; }
	[ -z "$expected" ] || grep -qF "$expected" <<< "$3" || { ktap_fail "$title: \"$expected\" not logged"; return; }
	[ "$expected" = "$INVALID" ] || ! grep -qF "$INVALID" <<< "$3" || { ktap_fail "$title: logged as invalid"; return; }
	ktap_pass "$title"
}

verdict_case()
{
	local i
	local -a reached logs

	tc_load tc_verdict.bpf.o || { verdict_fail "failed to load/attach TC program"; return 1; }

	mark_dmesg
	run_script --context=softirq "tests/tc/verdict"
	for i in "${!VERDICT_CASES[@]}"; do
		ip netns exec "$NETNS" ping -c 1 -W 2 -s "${VERDICT_PAYLOADS[$i]}" "$HOST" > /dev/null 2>&1
		reached[$i]=$?
		logs[$i]=$(dmesg_since)
		mark_dmesg
	done

	tc_unload
	lunatik stop tests/tc/verdict > /dev/null 2>&1

	for i in "${!VERDICT_CASES[@]}"; do
		verdict_check "$i" "${reached[$i]}" "${logs[$i]}"
	done
}

# the program the device carries is named for the script, and the ping alone decides: both programs
# read it through packet.lua's isping, the predicate the callbacks use, compiled as a subprogram
compiled_case()
{
	local script="$1" expect_reachable="$2" title="$3"
	local output attached reached

	output=$(lunatik run --dev="$IFACE" "tests/tc/$script" 2>&1)
	if grep -qF "$NOTCX" <<< "$output"; then
		ktap_skip "$title ($NOTCX)"; return 0
	fi
	attached=$(bpftool net show dev "$IFACE" | grep -c "tcx/egress $script ")
	ip netns exec "$NETNS" ping -c 1 -W 2 "$HOST" > /dev/null 2>&1
	reached=$?
	lunatik stop "tests/tc/$script" > /dev/null 2>&1

	[ -z "$output" ] || { comment "$output"; ktap_fail "$title"; return 1; }
	[ "$attached" -eq 1 ] || { ktap_fail "$title: $IFACE carries no tcx/egress $script"; return 1; }
	if [ "$expect_reachable" = "yes" ] && [ "$reached" -ne 0 ]; then
		ktap_fail "$title: expected PASS but ping was blocked"; return 1
	fi
	if [ "$expect_reachable" = "no" ] && [ "$reached" -eq 0 ]; then
		ktap_fail "$title: expected DROP but ping got through"; return 1
	fi
	ktap_pass "$title"
}

ifname_case()
{
	local ifindex read

	command -v nsenter > /dev/null 2>&1 ||
		{ echo "# SKIP: nsenter not available"; ktap_skip "$IFNAME"; return 0; }
	tc_load tc_pass.bpf.o "$PEER" peer_tc ||
		{ tc_unload "$PEER" peer_tc; ktap_fail "$IFNAME: failed to load/attach TC program"; return 1; }

	mark_dmesg
	run_script --context=softirq "tests/tc/pass"
	# the echo reply leaves the namespace by the peer's egress, where the classifier sits
	ping -c 1 -W 2 "$TARGET" > /dev/null 2>&1

	tc_unload "$PEER" peer_tc
	lunatik stop tests/tc/pass > /dev/null 2>&1

	check_dmesg || { ktap_fail "$IFNAME: script raised an error"; return 1; }
	ifindex=$(ip netns exec "$NETNS" cat "/sys/class/net/$PEER/ifindex")
	read=$(dmesg_since | sed -n 's/.*tc pass test pass: .* read back on //p' | sort -u)
	[ "$read" = "$PEER $ifindex" ] ||
		{ ktap_fail "$IFNAME"; comment "read: ${read:-nothing}, want: $PEER $ifindex"; return 1; }
	ktap_pass "$IFNAME"
}

reload_case()
{
	local before reloaded

	tc_load tc_pass.bpf.o || { ktap_fail "$RELOADED: failed to load/attach TC program"; return 1; }

	mark_dmesg
	run_script --context=softirq "tests/tc/pass"
	ip netns exec "$NETNS" ping -c 1 -W 2 "$HOST" > /dev/null 2>&1
	before=$(dmesg_since)
	lunatik reload > /dev/null 2>&1
	reloaded=$?
	mark_dmesg
	run_script --context=softirq "tests/tc/pass"
	ip netns exec "$NETNS" ping -c 1 -W 2 "$HOST" > /dev/null 2>&1

	tc_unload
	lunatik stop tests/tc/pass > /dev/null 2>&1

	grep -qE "$KTAP_ERRORS" <<< "$before" && { ktap_fail "$RELOADED: script raised an error"; return 1; }
	grep -qF "tc pass test pass" <<< "$before" || { ktap_fail "$RELOADED: the callback did not run before the reload"; return 1; }
	[ "$reloaded" -eq 0 ] || { ktap_fail "$RELOADED: lunatik reload failed"; return 1; }
	check_dmesg || { ktap_fail "$RELOADED: script raised an error"; return 1; }
	dmesg_since | grep -qF "tc pass test pass" || { ktap_fail "$RELOADED: the callback did not run after the reload"; return 1; }
	ktap_pass "$RELOADED"
}

run_case tc_pass.bpf.o pass.lua yes "tc pass" \
	"tc pass test pass: packet and argument content verified, priority and mark read back" --context=softirq
run_case tc_drop.bpf.o drop.lua no "tc drop" \
	"tc drop test pass: verdict set to drop" --context=softirq --percpu
replaced_case
run_case tc_reattach.bpf.o reattach.lua yes "tc reattach" \
	"tc reattach test pass: re-attach installed the last callback" --context=softirq
detach_case
DIRECTION=ingress run_case tc_kept.bpf.o kept.lua yes "tc kept" \
	"tc kept: a ctx kept past its callback raises from both methods" --context=softirq

mark_dmesg
run_script "tests/tc/attach_sleepable"
check_dmesg || { ktap_totals; exit 1; }
lunatik stop tests/tc/attach_sleepable > /dev/null 2>&1
ktap_pass "tc attach: refuses a sleepable runtime"

zerokey_case

run_case tc_data.bpf.o data.lua yes "tc data" \
	"tc data: \"net\" starts at the IP header, and the views end at the frame's tail" --context=softirq

nonlinear_case
checksum_case
copy_case
run_case tc_resend.bpf.o resend.lua yes "tc resend" "$RESENT" --context=softirq
shared_case
macsec_case
teardown_case
route_case
run_case tc_null.bpf.o null.lua yes "tc null" "$NULLED" --context=softirq
verdict_case
compiled_case compiled_pass yes "tc compiled pass: a compiled program lets the ping through"
compiled_case compiled_drop no "tc compiled drop: a compiled program blocks the ping"
ifname_case
reload_case

ktap_totals

