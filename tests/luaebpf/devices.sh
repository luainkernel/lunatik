#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests a compiled program on several devices: the devices of a run, and what `lunatik attach` and
# `lunatik detach` change of them. The program of gate.bpf.lua decides on the frames a device
# receives by one entry of a map, and keeps in another what it decided last on each device.
#   - a run on two devices pins a link for each beside one set of maps, both devices carry one
#     program, and a value written once into the map changes what it decides on both
#   - a detach of one device takes the program off it and removes its pin, while the other device
#     keeps the program, which decides by a value written after it
#   - an attach puts the program the run loaded, over its maps, on a second device again, though the
#     object is gone from the disk, and a value written before it decides there, then one written after
#   - a run on a device with no dot takes one whose name holds a dot by an attach, which pins its
#     link with the dot spelled `%`, and leaves it by a detach, the first device keeping its program
#   - an attach of an XDP program, by the hook its link holds
#   - an attach takes the programs from the device that holds them all: one whose pin the case
#     removes, as an attach cut short leaves it, holds one of the two, and the third device takes both
#   - an attach is refused, exit 1, for a device the run holds, and for a script that runs on none,
#     and one that fails on its second device takes back the link of its first and leaves the run's
#   - a detach is refused, exit 1, for a device the run does not hold, one it names after a device
#     the run holds among them, and where it would leave the run on none, with nothing detached
#   - the link of a device that has left the host still counts as held: an attach of the name is
#     refused, and a detach of it removes the pin
#   - a run that fails on its second device leaves no root, no runtime and nothing on the first
#   - an attach and a detach of a script with a kernel script leave its runtime running, and so does
#     an attach that fails on its second device and takes back the link of its first; the stop that
#     follows takes the runtime and the program on the added device down
#
# Usage: sudo bash tests/luaebpf/devices.sh

DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"
source "$DIR/common.sh"

NOTCX="tcx needs libbpf 1.3.0" # lualoader_open, luaebpf/loader.c
DOTTED=luaebpf.2
DOTTEDPEER=luaebpf3
HELD="keeper-$LUAEBPF_DEV-link"
ERRORS="luaebpf_errors luaebpf_errors-lines"
# the pair's addresses, and a neighbor of each no host answers for, so a ping of it broadcasts an ARP request
declare -A ADDRESS=([$LUAEBPF_DEV]=198.51.100.1/30 [$LUAEBPF_PEER]=198.51.100.5/30)
declare -A NEIGHBOR=([$LUAEBPF_DEV]=198.51.100.2 [$LUAEBPF_PEER]=198.51.100.6)
PASSED=0 # TC_ACT_OK @ include/uapi/linux/pkt_cls.h
DROPPED=2 # TC_ACT_SHOT
LUAEBPF_RUNS="gate alone chained loader"
GATE=tests/luaebpf/gate
trap 'ip link del "$DOTTED" 2>/dev/null; cleanup' EXIT

# the four bytes of a number in the host's order, in hex
word() {
	printf '%08x' "$1" | sed 's/../&\n/g' | { if [ "$(host_order)" = little ]; then tac; else cat; fi; } | tr '\n' ' '
}

# shut <0|1>: writes once into the map the program decides by, 1 to drop what comes and 0 to pass it
shut() {
	# shellcheck disable=SC2046 # the bytes are words of the command line
	bpftool map update pinned "$LUAEBPF_ROOT/gate/gate" key hex 00 00 00 00 value hex $(word "$1")
}

# decided <device> <verdict>: what the program decided last on the device, which it keeps by its index
decided() {
	# shellcheck disable=SC2046 # the bytes are words of the command line
	bpftool map lookup pinned "$LUAEBPF_ROOT/gate/decided" key hex $(word "$(ip -o link show dev "$1" | cut -d: -f1)") \
		2>/dev/null | grep -qF "value: $(word "$2" | sed 's/ $//')"
}

# decides <device> <peer> <verdict>: the program decides <verdict> on an ARP request <peer> sends to <device>
decides() {
	ping -c 1 -W 1 -I "$2" "${NEIGHBOR[$2]}" > /dev/null 2>&1
	awaited decided "$1" "$3" || echo "the program did not decide $3 on $1"
}

# the program a pinned link of gate holds on a device
linked() {
	bpftool -j link show pinned "$LUAEBPF_ROOT/gate/keeper-$1-link" 2>/dev/null | grep -oP '"prog_id":\K[0-9]+'
}

listing() { ls "$LUAEBPF_ROOT/$1" 2>/dev/null | tr '\n' ' '; }

# refused <message> <command>...: the command exits 1 with a message <message> opens, or what it did is printed
refused() {
	local message="$1" output status
	shift
	output=$(lunatik "$@" 2>&1)
	status=$?
	[ "$status" -eq 1 ] && [[ "$output" == "lunatik: $message"* ]] || echo "lunatik $* exited $status: $output"
}

# what each device of the pair and $DOTTED carries, and the root of gate, which a refusal leaves as they are
state() { echo "$(luaebpf_attached) $(luaebpf_attached "$LUAEBPF_PEER") $(luaebpf_attached "$DOTTED") $(listing gate)"; }

dotted() {
	ip link add "$DOTTED" type veth peer name "$DOTTEDPEER" && ip link set "$DOTTED" up && ip link set "$DOTTEDPEER" up
}

ip link del "$DOTTED" 2>/dev/null
luaebpf_start 11
luaebpf_device || fail "luaebpf: the case could not create $LUAEBPF_DEV"
dotted || fail "luaebpf: the case could not create $DOTTED"
ip addr add "${ADDRESS[$LUAEBPF_DEV]}" dev "$LUAEBPF_DEV" && ip addr add "${ADDRESS[$LUAEBPF_PEER]}" dev "$LUAEBPF_PEER" ||
	fail "luaebpf: the case could not address its pair"
for name in gate alone chained loader; do
	output=$(luaebpf_stage "$name") || { comment "$output"; fail "luaebpf: $name.bpf.lua did not compile"; }
done

output=$(lunatik run --dev="$LUAEBPF_DEV" --dev="$LUAEBPF_PEER" "$GATE" 2>&1)
status=$?
grep -qF "$NOTCX" <<< "$output" && skip_script "luaebpf: $NOTCX"
pinned=$(listing gate)
first=$(luaebpf_attached)
second=$(luaebpf_attached "$LUAEBPF_PEER")
passing=$(shut 0; decides "$LUAEBPF_DEV" "$LUAEBPF_PEER" $PASSED; decides "$LUAEBPF_PEER" "$LUAEBPF_DEV" $PASSED)
dropping=$(shut 1; decides "$LUAEBPF_DEV" "$LUAEBPF_PEER" $DROPPED; decides "$LUAEBPF_PEER" "$LUAEBPF_DEV" $DROPPED)

[ "$status" -eq 0 ] && [ -z "$output" ] || { comment "$output"; fail "luaebpf: the run on two devices exited $status"; }
[ "$pinned" = "decided gate $HELD keeper-$LUAEBPF_PEER-link $ERRORS " ] ||
	fail "luaebpf: the root of a run on two devices holds '$pinned'"
[ -n "$first" ] && [ "$first" = "$second" ] ||
	fail "luaebpf: $LUAEBPF_DEV carries program '$first' and $LUAEBPF_PEER '$second'"
[ -z "$passing$dropping" ] || { comment "$passing$dropping"; fail "luaebpf: one value did not decide on both devices"; }
ktap_pass "luaebpf: a run on two devices attaches one program to both, over one set of maps"

output=$(lunatik detach --dev="$LUAEBPF_PEER" "$GATE" 2>&1)
status=$?
pinned=$(listing gate)
kept=$(luaebpf_attached)
left=$(luaebpf_attached "$LUAEBPF_PEER")
passing=$(shut 0; decides "$LUAEBPF_DEV" "$LUAEBPF_PEER" $PASSED)

[ "$status" -eq 0 ] && [ -z "$output" ] || { comment "$output"; fail "luaebpf: the detach of a device exited $status"; }
[ "$pinned" = "decided gate $HELD $ERRORS " ] || fail "luaebpf: the detach of a device left the root holding '$pinned'"
[ -z "$left" ] && [ "$kept" = "$first" ] ||
	fail "luaebpf: the detach left program '$left' on $LUAEBPF_PEER and '$kept' on $LUAEBPF_DEV"
[ -z "$passing" ] || { comment "$passing"; fail "luaebpf: the device left to the run does not decide by the map"; }
ktap_pass "luaebpf: a detach takes one device's program off, and the other keeps deciding"

rm -f "$LUAEBPF_OBJECTS/gate.bpf.o"
output=$(lunatik attach --dev="$LUAEBPF_PEER" "$GATE" 2>&1)
status=$?
pinned=$(listing gate)
added=$(luaebpf_attached "$LUAEBPF_PEER")
# before its detach the program last dropped on the device, so decided reads PASSED only once it runs there again
passing=$(decides "$LUAEBPF_PEER" "$LUAEBPF_DEV" $PASSED)
dropping=$(shut 1; decides "$LUAEBPF_PEER" "$LUAEBPF_DEV" $DROPPED)

[ "$status" -eq 0 ] && [ -z "$output" ] || { comment "$output"; fail "luaebpf: the attach of a device exited $status"; }
[ "$pinned" = "decided gate $HELD keeper-$LUAEBPF_PEER-link $ERRORS " ] ||
	fail "luaebpf: the attach of a device left the root holding '$pinned'"
[ "$added" = "$first" ] || fail "luaebpf: the attach put program '$added' on $LUAEBPF_PEER, not the run's '$first'"
[ -z "$passing$dropping" ] ||
	{ comment "$passing$dropping"; fail "luaebpf: the added device does not decide by the run's map"; }
ktap_pass "luaebpf: an attach puts the program the run loaded on another device, over the run's maps"

output=$(lunatik attach --dev="$DOTTED" "$GATE" 2>&1)
status=$?
spelled=$(linked "${DOTTED/./%}")
added=$(luaebpf_attached "$DOTTED")
detached=$(lunatik detach --dev="$DOTTED" "$GATE" 2>&1)
gone=$?
pinned=$(listing gate)
left=$(luaebpf_attached "$DOTTED")
kept=$(luaebpf_attached)

[ "$status" -eq 0 ] && [ -z "$output" ] || { comment "$output"; fail "luaebpf: the attach of $DOTTED exited $status"; }
[ "$added" = "$first" ] && [ "$spelled" = "$first" ] ||
	fail "luaebpf: $DOTTED carries program '$added' and its pin holds '$spelled', not the run's '$first'"
[ "$gone" -eq 0 ] && [ -z "$detached" ] || { comment "$detached"; fail "luaebpf: the detach of $DOTTED exited $gone"; }
[ "$pinned" = "decided gate $HELD keeper-$LUAEBPF_PEER-link $ERRORS " ] && [ -z "$left" ] && [ "$kept" = "$first" ] ||
	fail "luaebpf: the detach of $DOTTED left '$pinned', program '$left' on it and '$kept' on $LUAEBPF_DEV"
ktap_pass "luaebpf: a device whose name holds a dot is attached and detached by its name"

before=$(state)
output=$(
	refused "$GATE is already running on $LUAEBPF_PEER" attach --dev="$DOTTED" --dev="$LUAEBPF_PEER" "$GATE"
	refused "tests/luaebpf/chained is not running on any device" attach --dev="$DOTTED" tests/luaebpf/chained
	refused "couldn't find device luaebpf-absent" attach --dev="$DOTTED" --dev=luaebpf-absent "$GATE"
)
after=$(state)

[ -z "$output" ] || { comment "$output"; fail "luaebpf: an attach the run cannot take was not refused"; }
[ "$after" = "$before" ] || fail "luaebpf: a refused attach left '$after', where the run held '$before'"
ktap_pass "luaebpf: an attach of a held device, of no run or of an absent device leaves the run as it was"

output=$(
	refused "$GATE is not running on $DOTTED" detach --dev="$LUAEBPF_PEER" --dev="$DOTTED" "$GATE"
	refused "detach would leave $GATE on no device" detach --dev="$LUAEBPF_PEER" --dev="$LUAEBPF_DEV" "$GATE"
	refused "tests/luaebpf/chained is not running on any device" detach --dev="$LUAEBPF_DEV" tests/luaebpf/chained
)
after=$(state)

[ -z "$output" ] || { comment "$output"; fail "luaebpf: a detach the run cannot take was not refused"; }
[ "$after" = "$before" ] || fail "luaebpf: a refused detach left '$after', where the run held '$before'"
ktap_pass "luaebpf: a detach of a device not held, or of every device, detaches nothing"

output=$(lunatik attach --dev="$DOTTED" "$GATE" 2>&1)
ip link del "$DOTTED"
held=$(refused "$GATE is already running on $DOTTED" attach --dev="$DOTTED" "$GATE")
detached=$(lunatik detach --dev="$DOTTED" "$GATE" 2>&1)
gone=$?
after=$(listing gate)
lunatik stop "$GATE" > /dev/null 2>&1
dotted || fail "luaebpf: the case could not create $DOTTED again"

[ -z "$output$held" ] || { comment "$output$held"; fail "luaebpf: the link of a device that left the host is not held"; }
[ "$gone" -eq 0 ] && [ -z "$detached" ] ||
	{ comment "$detached"; fail "luaebpf: the detach of a device that left the host exited $gone"; }
[ "$after" = "$pinned" ] || fail "luaebpf: the detach of a device that left the host left the root holding '$after'"
ktap_pass "luaebpf: a device that has left the host is held until a detach removes its pin"

output=$(lunatik run --dev="$LUAEBPF_DEV" tests/luaebpf/alone 2>&1; lunatik attach --dev="$DOTTED" tests/luaebpf/alone 2>&1)
first=$(luaebpf_attached)
added=$(luaebpf_attached "$DOTTED")
lunatik stop tests/luaebpf/alone > /dev/null 2>&1
left=$(luaebpf_attached; luaebpf_attached "$DOTTED")

[ -z "$output" ] || { comment "$output"; fail "luaebpf: the attach of an XDP program failed"; }
[ -n "$first" ] && [ "$added" = "$first" ] ||
	fail "luaebpf: $DOTTED carries XDP program '$added', not the run's '$first'"
[ -z "$left" ] || fail "luaebpf: the stop of a run on two devices left program '$left'"
ktap_pass "luaebpf: an attach puts an XDP program on another device, and a stop takes it off both"

output=$(lunatik run --dev="$LUAEBPF_DEV" --dev="$LUAEBPF_PEER" tests/luaebpf/chained 2>&1)
run=$(luaebpf_attached | sort)
rm -f "$LUAEBPF_ROOT/chained/inner-$LUAEBPF_DEV-link"
output="$output$(lunatik attach --dev="$DOTTED" tests/luaebpf/chained 2>&1)"
added=$(luaebpf_attached "$DOTTED" | sort)
lunatik stop tests/luaebpf/chained > /dev/null 2>&1

[ -z "$output" ] || { comment "$output"; fail "luaebpf: the attach beside a device that lacks a program failed"; }
[ -n "$run" ] && [ "$added" = "$run" ] || fail "luaebpf: $DOTTED carries programs '$added', not the run's '$run'"
ktap_pass "luaebpf: an attach takes the programs from the device that holds them all"

luaebpf_undone "a run that fails on its second device leaves nothing on its first" \
	alone 1 "couldn't find device luaebpf-absent" --dev="$LUAEBPF_DEV" --dev=luaebpf-absent

output=$(lunatik run --dev="$LUAEBPF_DEV" tests/luaebpf/loader 2>&1
	lunatik attach --dev="$LUAEBPF_PEER" tests/luaebpf/loader 2>&1
	lunatik detach --dev="$LUAEBPF_DEV" tests/luaebpf/loader 2>&1)
failed=$(refused "couldn't find device luaebpf-absent" attach --dev="$LUAEBPF_DEV" --dev=luaebpf-absent tests/luaebpf/loader)
listed=$(lunatik list)
left=$(luaebpf_attached)
added=$(luaebpf_attached "$LUAEBPF_PEER")
lunatik stop tests/luaebpf/loader > /dev/null 2>&1
residue="$(luaebpf_residue loader)$(luaebpf_attached "$LUAEBPF_PEER")"

[ -z "$output" ] || { comment "$output"; fail "luaebpf: the move of a script with a runtime to another device failed"; }
[ -z "$failed" ] || { comment "$failed"; fail "luaebpf: an attach of the moved script to an absent device was not refused"; }
grep -qxF tests/luaebpf/loader <<< "$listed" || fail "luaebpf: an attach and a detach left the runtimes '$listed'"
[ -z "$left" ] && [ -n "$added" ] ||
	fail "luaebpf: the move left program '$left' on $LUAEBPF_DEV and '$added' on $LUAEBPF_PEER"
[ -z "$residue" ] || fail "luaebpf: the stop of the moved script left $residue"
ktap_pass "luaebpf: an attach and a detach leave the runtime of the script running"

check_dmesg
ktap_totals
[ $KTAP_FAIL -eq 0 ]

