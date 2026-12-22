#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ashwani Kumar Kamal <ashwanikamal.im421@gmail.com>
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests the XDP dispatch path by loading an XDP program with bpftool and
# attaching it to a veth pair whose peer sits in a network namespace, so a
# ping from the namespace traverses the hook regardless of the host setup.
#
# The detach callback detaches on the first ping, then holds its context only in a
# weak table, drops its parameter and collects: the dispatcher clears that context
# after the callback returns, so the collection must leave it, and the callback
# reports a failure when the weak table lost it. Its verdict drops the first ping,
# and the second passes with the kfunc logging no callback attached.
#
# The kept callback keeps its context when it sees the ping and passes the packet, which then
# reaches the netfilter hook the script registers on LOCAL_IN, outside the callback: there each
# accessor must raise "ctx is not set". The hook stops at the first that does not, and reads
# packet and argument first, since a build without the check dereferences NULL in the other two.
# The hook alone reports the pass, so the case fails when the ping never reaches it.
#
# The verdict cases send one ping each, whose payload size picks what the callback
# of verdict.lua answers: nothing, a value that is not a number, an action as a
# string, a number past the XDP actions, one below them, one whose low 32 bits are
# DROP, or a raise. Each makes bpf_luaxdp_run return -1, on which the program passes
# the ping and returns anything else as it came, so a value the kfunc let through
# reaches the kernel; the five that are not an action log "invalid action", which
# no other case logs, and each case reads back the line its callback printed.
#
# The null case's program looks up a map that holds nothing and passes on the NULL it got, untested,
# with the size of the map's value: the program loads, and the callback finds an empty argument. A
# build whose kfunc keeps the size hands Lua eight bytes at address 0, so the callback reads the
# argument's length and none of its bytes.
#
# The closing case pings a script whose callback answers, then stops it in the background: a
# finalizer prints a line and holds the stop, with the runtime closed and still registered, and
# the ping sent then has lunatik_run return -ENXIO to the kfunc. The program drops a ping only on
# exactly -1, so a build whose kfunc answers the errno as it came lets that ping through. The stop
# still runs once the ping is over, so the -1 is not the one a runtime no longer registered gets.
#
# The compiled cases attach no C program: `lunatik run --dev=` loads the object `make install`
# compiled from compiled_pass.bpf.lua or compiled_drop.bpf.lua, with no kernel script and no
# callback, so the verdict is read off the ping and the program off the device.
#
# The reload case keeps the pass program attached across `lunatik reload`: the
# program holds luaxdp loaded while lunatik_run unloads and loads again with a new
# _ENV. A ping before the reload has the kfunc find the pass script, and the one
# after it reaches the callback of the script run again only through the new
# _ENV.runtimes; a kfunc that kept the table it first found looks the key up in the
# one the runner emptied, and the callback never runs. The case runs last, since
# the reload replaces every module nothing holds.
#
# Usage: sudo bash tests/xdp/test_xdp.sh

MODULE="luaxdp"
IFACE="lunatik0"
PEER="lunatik1"
NETNS="lunatik_xdp"
PIN="/sys/fs/bpf/xdp"
TARGET="10.199.0.1"
MAC="02:00:00:00:c7:01"
PREFIX="xdp verdict: "
INVALID="$MODULE: invalid action"
RAISED="${PREFIX}raised"
NULLED="xdp null: a NULL argument reaches the callback empty, whatever its size"
CLOSING="xdp closing: a call while the script stops returns exactly -1"
RELOADED="xdp reload: the callback runs after lunatik_run reloads under an attached program"

# the verdict cases: the payload sizes verdict.lua reads, the case each picks, what it logs
VERDICT_PAYLOADS=(101 102 103 104 105 106 107)
VERDICT_CASES=(none boolean string range wrap raise below)
VERDICT_LOGS=("" "$INVALID" "$INVALID" "$INVALID" "$INVALID" "$RAISED" "$INVALID")
VERDICT_TITLES=(
	"xdp verdict: a callback that returns nothing leaves the verdict to the program"
	"xdp verdict: a value that is not a number is refused and logged"
	"xdp verdict: an action as a string is refused and logged"
	"xdp verdict: a number past the XDP actions is refused and logged"
	"xdp verdict: a number whose low 32 bits are DROP is refused and logged"
	"xdp verdict: a callback that raises leaves the verdict to the program"
	"xdp verdict: a number below the XDP actions is refused and logged"
)

DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"

ktap_header
ktap_plan 21

skip_all()
{
	echo "# SKIP: $1"
	ktap_skip "xdp pass: verdict enforced, packet, argument and receive queue verified"
	ktap_skip "xdp drop: verdict enforced correctly"
	ktap_skip "xdp reattach: only the last attached callback runs"
	ktap_skip "xdp detach: callback stops firing and traffic resumes"
	ktap_skip "xdp kept: a ctx kept past its callback raises from every accessor"
	ktap_skip "xdp attach: refuses a sleepable runtime"
	ktap_skip "xdp zero-key: a zero-sized key is rejected without a crash"
	ktap_skip "xdp process: a process-context runtime under the key is not dispatched"
	ktap_skip "xdp percpu: the callback runs on the instance of the receiving CPU"
	ktap_skip "$NULLED"
	ktap_skip "$CLOSING"
	ktap_skip "xdp compiled pass: a compiled program lets the ping through"
	ktap_skip "xdp compiled drop: a compiled program blocks the ping"
	for title in "${VERDICT_TITLES[@]}"; do
		ktap_skip "$title"
	done
	ktap_skip "$RELOADED"
	ktap_totals
	exit 0
}

cat /sys/module/$MODULE/refcnt > /dev/null 2>&1 || skip_all "$MODULE not loaded"
[ -f /sys/kernel/btf/$MODULE ] || skip_all "$MODULE built without BTF (make btf_install, rebuild)"
command -v bpftool > /dev/null 2>&1 || skip_all "bpftool not available"
command -v clang > /dev/null 2>&1 || skip_all "clang not available"

cleanup()
{
	bpftool net detach xdp dev "$IFACE" 2>/dev/null
	rm -f "${PIN}_pass" "${PIN}_drop" "${PIN}_reattach" "${PIN}_detach" "${PIN}_kept" "${PIN}_zerokey" "${PIN}_process" "${PIN}_percpu"
	rm -f "${PIN}_verdict" "${PIN}_reload" "${PIN}_null" "${PIN}_closing"
	lunatik stop tests/xdp/pass > /dev/null 2>&1
	lunatik stop tests/xdp/drop > /dev/null 2>&1
	lunatik stop tests/xdp/reattach > /dev/null 2>&1
	lunatik stop tests/xdp/detach > /dev/null 2>&1
	lunatik stop tests/xdp/kept > /dev/null 2>&1
	lunatik stop tests/xdp/attach_sleepable > /dev/null 2>&1
	lunatik stop tests/xdp/process > /dev/null 2>&1
	lunatik stop tests/xdp/percpu > /dev/null 2>&1
	lunatik stop tests/xdp/verdict > /dev/null 2>&1
	lunatik stop tests/xdp/null > /dev/null 2>&1
	lunatik stop tests/xdp/closing > /dev/null 2>&1
	lunatik stop tests/xdp/compiled_pass > /dev/null 2>&1
	lunatik stop tests/xdp/compiled_drop > /dev/null 2>&1
	ip netns del "$NETNS" 2>/dev/null
	ip link del "$IFACE" 2>/dev/null
}

trap cleanup EXIT
cleanup

make -C "$DIR" || { ktap_fail "failed to build XDP program"; ktap_totals; exit 1; }

ip netns add "$NETNS"
# the namespace pins $MAC: a random address is one a host process may replace, as udev's MACAddressPolicy does
ip link add "$IFACE" address "$MAC" type veth peer name "$PEER"
ip link set "$PEER" netns "$NETNS"
ip addr add "$TARGET/24" dev "$IFACE"
ip link set "$IFACE" up
ip netns exec "$NETNS" ip addr add 10.199.0.2/24 dev "$PEER"
ip netns exec "$NETNS" ip link set "$PEER" up

# pin the neighbor entries so ARP never competes with ICMP for the verdict
PEER_MAC=$(ip netns exec "$NETNS" cat /sys/class/net/$PEER/address)
ip neigh replace 10.199.0.2 lladdr "$PEER_MAC" dev "$IFACE" nud permanent
ip netns exec "$NETNS" ip neigh replace "$TARGET" lladdr "$MAC" dev "$PEER" nud permanent

run_case()
{
	local obj="$1" pin="$2" script="$3" expect_reachable="$4" label="$5" title="$6"
	shift 6

	bpftool prog load "$DIR/$obj" "$pin" type xdp ||
		{ ktap_fail "$label: failed to load XDP program"; return 1; }
	bpftool net attach xdp pinned "$pin" dev "$IFACE" ||
		{ ktap_fail "$label: failed to attach XDP program"; rm -f "$pin"; return 1; }

	mark_dmesg
	run_script "$@" "tests/xdp/$script"

	ip netns exec "$NETNS" ping -c 1 -W 2 "$TARGET" > /dev/null 2>&1
	local reached=$?

	bpftool net detach xdp dev "$IFACE" 2>/dev/null
	rm -f "$pin"
	lunatik stop "tests/xdp/${script%.lua}" > /dev/null 2>&1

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
	bpftool prog load "$DIR/xdp_detach.bpf.o" "${PIN}_detach" type xdp ||
		{ ktap_fail "xdp detach: failed to load XDP program"; return 1; }
	bpftool net attach xdp pinned "${PIN}_detach" dev "$IFACE" ||
		{ ktap_fail "xdp detach: failed to attach XDP program"; rm -f "${PIN}_detach"; return 1; }

	mark_dmesg
	run_script --context=softirq "tests/xdp/detach"

	ip netns exec "$NETNS" ping -c 1 -W 2 "$TARGET" > /dev/null 2>&1
	local dropped=$?
	ip netns exec "$NETNS" ping -c 1 -W 2 "$TARGET" > /dev/null 2>&1
	local resumed=$?

	bpftool net detach xdp dev "$IFACE" 2>/dev/null
	rm -f "${PIN}_detach"
	lunatik stop tests/xdp/detach > /dev/null 2>&1

	check_dmesg || { ktap_fail "xdp detach: script raised an error"; return 1; }
	dmesg_since | grep -qF "xdp detach test fail" && { ktap_fail "xdp detach: the context was collected inside its callback"; return 1; }
	[ "$dropped" -ne 0 ] || { ktap_fail "xdp detach: the first ping should have been dropped"; return 1; }
	[ "$resumed" -eq 0 ] || { ktap_fail "xdp detach: traffic did not resume after detach"; return 1; }
	dmesg_since | grep -qF "xdp detach test pass" || { ktap_fail "xdp detach: callback did not run"; return 1; }
	dmesg_since | grep -qF "no callback attached" || { ktap_fail "xdp detach: the kfunc did not report the missing callback"; return 1; }
	ktap_pass "xdp detach: callback stops firing and traffic resumes"
}

zerokey_case()
{
	bpftool prog load "$DIR/xdp_zerokey.bpf.o" "${PIN}_zerokey" type xdp ||
		{ ktap_fail "xdp zero-key: failed to load XDP program"; return 1; }
	bpftool net attach xdp pinned "${PIN}_zerokey" dev "$IFACE" ||
		{ ktap_fail "xdp zero-key: failed to attach XDP program"; rm -f "${PIN}_zerokey"; return 1; }

	mark_dmesg
	ip netns exec "$NETNS" ping -c 1 -W 2 "$TARGET" > /dev/null 2>&1
	local reached=$?

	bpftool net detach xdp dev "$IFACE" 2>/dev/null
	rm -f "${PIN}_zerokey"

	# the program drops on rejection, so a working guard blocks the ping: reachable means
	# the kfunc was never exercised, a clean dmesg alone would be a false pass
	check_dmesg || { ktap_fail "xdp zero-key: the kfunc crashed on a zero-sized key"; return 1; }
	[ "$reached" -ne 0 ] || { ktap_fail "xdp zero-key: ping passed, the kfunc did not run"; return 1; }
	ktap_pass "xdp zero-key: a zero-sized key is rejected without a crash"
}

process_case()
{
	bpftool prog load "$DIR/xdp_process.bpf.o" "${PIN}_process" type xdp ||
		{ ktap_fail "xdp process: failed to load XDP program"; return 1; }
	bpftool net attach xdp pinned "${PIN}_process" dev "$IFACE" ||
		{ ktap_fail "xdp process: failed to attach XDP program"; rm -f "${PIN}_process"; return 1; }

	mark_dmesg
	run_script "tests/xdp/process"
	ip netns exec "$NETNS" ping -c 1 -W 2 "$TARGET" > /dev/null 2>&1

	bpftool net detach xdp dev "$IFACE" 2>/dev/null
	rm -f "${PIN}_process"
	lunatik stop tests/xdp/process > /dev/null 2>&1

	# the kfunc must refuse the runtime before taking its lock: reaching the handler
	# would take a mutex in softirq, which the missing-callback log betrays
	dmesg_since | grep -qF "no callback attached" && { ktap_fail "xdp process: the runtime was dispatched"; return 1; }
	dmesg_since | grep -qF "process-context runtime" || { ktap_fail "xdp process: the kfunc did not refuse the runtime"; return 1; }
	ktap_pass "xdp process: a process-context runtime under the key is not dispatched"
}

# the veth runs the receive softirq on the sending CPU, so the pinned ping picks the instance
percpu_case()
{
	local title="xdp percpu: the callback runs on the instance of the receiving CPU"
	local cpu hits
	cpu=$(sed 's/.*[-,]//' /sys/devices/system/cpu/online)
	[ "$cpu" -ge 1 ] || { ktap_skip "$title (needs >1 CPU)"; return 0; }
	command -v taskset > /dev/null 2>&1 || { ktap_skip "$title (taskset not available)"; return 0; }

	bpftool prog load "$DIR/xdp_percpu.bpf.o" "${PIN}_percpu" type xdp ||
		{ ktap_fail "xdp percpu: failed to load XDP program"; return 1; }
	bpftool net attach xdp pinned "${PIN}_percpu" dev "$IFACE" ||
		{ ktap_fail "xdp percpu: failed to attach XDP program"; rm -f "${PIN}_percpu"; return 1; }

	mark_dmesg
	run_script --context=softirq --percpu "tests/xdp/percpu"
	taskset -c "$cpu" ip netns exec "$NETNS" ping -c 3 -W 2 "$TARGET" > /dev/null 2>&1

	bpftool net detach xdp dev "$IFACE" 2>/dev/null
	rm -f "${PIN}_percpu"
	lunatik stop tests/xdp/percpu > /dev/null 2>&1

	check_dmesg || { ktap_fail "xdp percpu: script raised an error"; return 1; }
	hits=$(dmesg_since | grep -o "xdp percpu test hit: cpu [0-9]*" | sort -u)
	[ -n "$hits" ] || { ktap_fail "xdp percpu: the callback did not run"; return 1; }
	[ "$hits" = "xdp percpu test hit: cpu $cpu" ] ||
		{ ktap_fail "xdp percpu: expected the instance of CPU $cpu, got: $(echo $hits)"; return 1; }
	ktap_pass "$title"
}

closing_case()
{
	local answered stop dropped held

	bpftool prog load "$DIR/xdp_closing.bpf.o" "${PIN}_closing" type xdp ||
		{ ktap_fail "$CLOSING: failed to load XDP program"; return 1; }
	bpftool net attach xdp pinned "${PIN}_closing" dev "$IFACE" ||
		{ ktap_fail "$CLOSING: failed to attach XDP program"; rm -f "${PIN}_closing"; return 1; }

	mark_dmesg
	run_script --context=softirq "tests/xdp/closing"
	ip netns exec "$NETNS" ping -c 1 -W 2 "$TARGET" > /dev/null 2>&1
	answered=$?

	lunatik stop tests/xdp/closing > /dev/null 2>&1 &
	stop=$!
	awaited dmesg_reaches "xdp closing: held" 1
	ip netns exec "$NETNS" ping -c 1 -W 2 "$TARGET" > /dev/null 2>&1
	dropped=$?
	kill -0 "$stop" 2>/dev/null
	held=$?
	wait "$stop"

	bpftool net detach xdp dev "$IFACE" 2>/dev/null
	rm -f "${PIN}_closing"

	check_dmesg || { ktap_fail "$CLOSING: script raised an error"; return 1; }
	dmesg_since | grep -qF "xdp closing: answered" || { ktap_fail "$CLOSING: the callback did not run"; return 1; }
	[ "$answered" -eq 0 ] || { ktap_fail "$CLOSING: the ping before the stop was dropped"; return 1; }
	[ "$held" -eq 0 ] || { ktap_fail "$CLOSING: the stop ended before the ping did"; return 1; }
	[ "$dropped" -ne 0 ] || { ktap_fail "$CLOSING: the ping during the stop got through"; return 1; }
	ktap_pass "$CLOSING"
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

	bpftool prog load "$DIR/xdp_verdict.bpf.o" "${PIN}_verdict" type xdp ||
		{ verdict_fail "failed to load XDP program"; return 1; }
	bpftool net attach xdp pinned "${PIN}_verdict" dev "$IFACE" ||
		{ verdict_fail "failed to attach XDP program"; rm -f "${PIN}_verdict"; return 1; }

	mark_dmesg
	run_script --context=softirq "tests/xdp/verdict"
	for i in "${!VERDICT_CASES[@]}"; do
		ip netns exec "$NETNS" ping -c 1 -W 2 -s "${VERDICT_PAYLOADS[$i]}" "$TARGET" > /dev/null 2>&1
		reached[$i]=$?
		logs[$i]=$(dmesg_since)
		mark_dmesg
	done

	bpftool net detach xdp dev "$IFACE" 2>/dev/null
	rm -f "${PIN}_verdict"
	lunatik stop tests/xdp/verdict > /dev/null 2>&1

	for i in "${!VERDICT_CASES[@]}"; do
		verdict_check "$i" "${reached[$i]}" "${logs[$i]}"
	done
}

# the program the device carries is named for the script, and the ping alone decides: both programs
# read it through packet.lua's isping, the predicate the callbacks use, compiled as a subprogram
compiled_case()
{
	local script="$1" expect_reachable="$2" title="$3"
	local output attached named reached

	output=$(lunatik run --dev="$IFACE" "tests/xdp/$script" 2>&1)
	attached=$(bpftool net show dev "$IFACE" | grep -oP 'driver id \K[0-9]+')
	named=$(bpftool prog show id "$attached" 2>/dev/null | grep -oP 'name \K\S+')
	ip netns exec "$NETNS" ping -c 1 -W 2 "$TARGET" > /dev/null 2>&1
	reached=$?
	lunatik stop "tests/xdp/$script" > /dev/null 2>&1

	[ -z "$output" ] || { comment "$output"; ktap_fail "$title"; return 1; }
	[ "$named" = "$script" ] || { ktap_fail "$title: $IFACE carries '$named'"; return 1; }
	if [ "$expect_reachable" = "yes" ] && [ "$reached" -ne 0 ]; then
		ktap_fail "$title: expected PASS but ping was blocked"; return 1
	fi
	if [ "$expect_reachable" = "no" ] && [ "$reached" -eq 0 ]; then
		ktap_fail "$title: expected DROP but ping got through"; return 1
	fi
	ktap_pass "$title"
}

reload_case()
{
	local before reloaded

	bpftool prog load "$DIR/xdp_pass.bpf.o" "${PIN}_reload" type xdp ||
		{ ktap_fail "$RELOADED: failed to load XDP program"; return 1; }
	bpftool net attach xdp pinned "${PIN}_reload" dev "$IFACE" ||
		{ ktap_fail "$RELOADED: failed to attach XDP program"; rm -f "${PIN}_reload"; return 1; }

	mark_dmesg
	run_script --context=softirq "tests/xdp/pass"
	ip netns exec "$NETNS" ping -c 1 -W 2 "$TARGET" > /dev/null 2>&1
	before=$(dmesg_since)
	lunatik reload > /dev/null 2>&1
	reloaded=$?
	mark_dmesg
	run_script --context=softirq "tests/xdp/pass"
	ip netns exec "$NETNS" ping -c 1 -W 2 "$TARGET" > /dev/null 2>&1

	bpftool net detach xdp dev "$IFACE" 2>/dev/null
	rm -f "${PIN}_reload"
	lunatik stop tests/xdp/pass > /dev/null 2>&1

	grep -qE "$KTAP_ERRORS" <<< "$before" && { ktap_fail "$RELOADED: script raised an error"; return 1; }
	grep -qF "xdp pass test pass" <<< "$before" || { ktap_fail "$RELOADED: the callback did not run before the reload"; return 1; }
	[ "$reloaded" -eq 0 ] || { ktap_fail "$RELOADED: lunatik reload failed"; return 1; }
	check_dmesg || { ktap_fail "$RELOADED: script raised an error"; return 1; }
	dmesg_since | grep -qF "xdp pass test pass" || { ktap_fail "$RELOADED: the callback did not run after the reload"; return 1; }
	ktap_pass "$RELOADED"
}

run_case xdp_pass.bpf.o "${PIN}_pass" pass.lua yes "xdp pass" \
	"xdp pass: verdict enforced, packet, argument and receive queue verified" --context=softirq
run_case xdp_drop.bpf.o "${PIN}_drop" drop.lua no "xdp drop" \
	"xdp drop: verdict enforced correctly" --context=softirq --percpu
run_case xdp_reattach.bpf.o "${PIN}_reattach" reattach.lua yes "xdp reattach" \
	"xdp reattach: only the last attached callback runs" --context=softirq
detach_case
run_case xdp_kept.bpf.o "${PIN}_kept" kept.lua yes "xdp kept" \
	"xdp kept: a ctx kept past its callback raises from every accessor" --context=softirq

mark_dmesg
run_script "tests/xdp/attach_sleepable"
check_dmesg || { ktap_totals; exit 1; }
lunatik stop tests/xdp/attach_sleepable > /dev/null 2>&1
ktap_pass "xdp attach: refuses a sleepable runtime"

zerokey_case
process_case
percpu_case
run_case xdp_null.bpf.o "${PIN}_null" null.lua yes "xdp null" "$NULLED" --context=softirq
verdict_case
closing_case
compiled_case compiled_pass yes "xdp compiled pass: a compiled program lets the ping through"
compiled_case compiled_drop no "xdp compiled drop: a compiled program blocks the ping"
reload_case

ktap_totals

