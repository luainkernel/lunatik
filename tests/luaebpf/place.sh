#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests the place `lunatik run` and `lunatik attach` give a script's TC programs on a device's tcx
# chain, which the case reads with `bpftool net show dev`. Three scripts, marker, counter and
# filter, take the object of chained.bpf.lua, two programs at tcx ingress whose names sort against
# their order in the file, so every chain read says the two keep that order.
#   - of three runs on one device, the one attached first with --first is still the first the chain
#     runs once the others attach, and again once it is stopped and run again
#   - --before puts a run before the first program of another, and --after after its last
#   - the place holds on every device of a run
#   - an attach gives the device it adds the place it names, --first, --after and --before, and with
#     none the programs go last, in their file's order
#   - a run placed beside a script that has no program on the device is undone, exit 1, naming both
#   - beside that script too, a run on a device that is not there is undone as not found, and one of an
#     XDP program as taking no place
#   - a run with a program at each hook, placed beside a script at ingress alone, is refused at egress,
#     exit 1, naming both and the hook, and undone, and the script at ingress keeps its programs
#   - an attach of the script with a program at each hook, run on another device, placed beside the
#     script at ingress is refused the same way, and takes back what it attached
#   - a run with a program at each hook, placed before a script with one at each, goes before it on
#     both chains
#   - a place for an XDP program is refused, exit 1, and the run undone
#   - a place beside a script with nothing pinned exits 1 before anything is touched, and one beside
#     the script itself exits 2 with the usage: a live run of the script keeps its programs through
#     both, where a run that got to its first step would have attached others
#
# Usage: sudo bash tests/luaebpf/place.sh

DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"
source "$DIR/common.sh"

NOTCX="tcx needs libbpf 1.3.0" # lualoader_open, luaebpf/loader.c
SCRIPTS="marker counter filter"
LUAEBPF_RUNS="$SCRIPTS alone sides twin"
MARKER=tests/luaebpf/marker
COUNTER=tests/luaebpf/counter
FILTER=tests/luaebpf/filter
SIDES=tests/luaebpf/sides
TWIN=tests/luaebpf/twin
trap cleanup EXIT

# the tcx chain of a device at a hook, $LUAEBPF_DEV and ingress unless named, each program as
# <script>:<program>, read from the pin that holds its link
chain() {
	local pin id
	declare -A name
	for pin in "$LUAEBPF_ROOT"/*/*-link; do
		id=$(bpftool -j link show pinned "$pin" 2>/dev/null | grep -oP '"id":\K[0-9]+' | head -1)
		name[${id:-none}]="$(basename "$(dirname "$pin")"):$(basename "$pin" | cut -d- -f1)"
	done
	for id in $(bpftool net show dev "${1:-$LUAEBPF_DEV}" | grep -F "tcx/${2:-ingress}" | grep -oP 'link_id \K[0-9]+'); do
		echo -n "${name[$id]:-link $id} "
	done
}

# the two programs of each script in turn, as chain prints them
pairs() {
	local script
	for script in "$@"; do
		echo -n "$script:outer $script:inner "
	done
}

halt() { lunatik stop "$@" > /dev/null 2>&1; }

luaebpf_start 13
luaebpf_device || fail "luaebpf: the case could not create $LUAEBPF_DEV"
for name in chained alone sides; do
	output=$(luaebpf_stage "$name") || { comment "$output"; fail "luaebpf: $name.bpf.lua did not compile"; }
done
for name in $SCRIPTS; do
	cp "$LUAEBPF_OBJECTS/chained.bpf.o" "$LUAEBPF_OBJECTS/$name.bpf.o" || fail "luaebpf: the case could not install $name"
done
cp "$LUAEBPF_OBJECTS/sides.bpf.o" "$LUAEBPF_OBJECTS/twin.bpf.o" || fail "luaebpf: the case could not install twin"

output=$(lunatik run --dev="$LUAEBPF_DEV" "$COUNTER" 2>&1)
grep -qF "$NOTCX" <<< "$output" && skip_script "luaebpf: $NOTCX"
output="$output$(lunatik run --dev="$LUAEBPF_DEV" --first "$MARKER" 2>&1
	lunatik run --dev="$LUAEBPF_DEV" "$FILTER" 2>&1)"
placed=$(chain)
output="$output$(lunatik stop "$MARKER" 2>&1)"
without=$(chain)
output="$output$(lunatik run --dev="$LUAEBPF_DEV" --first "$MARKER" 2>&1)"
again=$(chain)
halt "$MARKER"

[ -z "$output" ] || { comment "$output"; fail "luaebpf: a run with --first, or one beside it, failed"; }
[ "$placed" = "$(pairs marker counter filter)" ] || fail "luaebpf: with marker first the chain runs $placed"
[ "$without" = "$(pairs counter filter)" ] || fail "luaebpf: with marker stopped the chain runs $without"
[ "$again" = "$(pairs marker counter filter)" ] || fail "luaebpf: with marker run again first the chain runs $again"
ktap_pass "luaebpf: a run attached first keeps its place, and takes it again once stopped and run"

output=$(lunatik run --dev="$LUAEBPF_DEV" --before="$FILTER" "$MARKER" 2>&1)
before=$(chain)
halt "$MARKER"
output="$output$(lunatik run --dev="$LUAEBPF_DEV" --after="$COUNTER" "$MARKER" 2>&1)"
after=$(chain)
halt "$MARKER"

[ -z "$output" ] || { comment "$output"; fail "luaebpf: a run placed beside another failed"; }
[ "$before" = "$(pairs counter marker filter)" ] || fail "luaebpf: with marker before filter the chain runs $before"
[ "$after" = "$(pairs counter marker filter)" ] || fail "luaebpf: with marker after counter the chain runs $after"
ktap_pass "luaebpf: a run goes before the first program of the script it names, or after its last"

halt "$COUNTER" "$FILTER"
output=$(lunatik run --dev="$LUAEBPF_DEV" --dev="$LUAEBPF_PEER" "$COUNTER" 2>&1
	lunatik run --dev="$LUAEBPF_DEV" --dev="$LUAEBPF_PEER" --before="$COUNTER" "$MARKER" 2>&1)
first=$(chain)
second=$(chain "$LUAEBPF_PEER")
halt "$MARKER"

[ -z "$output" ] || { comment "$output"; fail "luaebpf: a run placed on two devices failed"; }
[ "$first" = "$(pairs marker counter)" ] && [ "$second" = "$first" ] ||
	fail "luaebpf: the chain of $LUAEBPF_DEV runs $first and that of $LUAEBPF_PEER $second"
ktap_pass "luaebpf: a run takes its place on each device it names"

# attached <option>...: the chain of $LUAEBPF_PEER once an attach with the options adds it to marker,
# or what the attach said
attached() {
	lunatik attach --dev="$LUAEBPF_PEER" "$@" "$MARKER" 2>&1
	chain "$LUAEBPF_PEER"
	lunatik detach --dev="$LUAEBPF_PEER" "$MARKER" 2>&1
}

output=$(lunatik run --dev="$LUAEBPF_DEV" "$MARKER" 2>&1; lunatik run --dev="$LUAEBPF_PEER" "$FILTER" 2>&1)
first=$(attached --first)
after=$(attached --after="$COUNTER")
last=$(attached)
before=$(attached --before="$FILTER")
halt "$FILTER"

[ -z "$output" ] || { comment "$output"; fail "luaebpf: the runs the attach is measured against failed"; }
[ "$first" = "$(pairs marker counter filter)" ] || fail "luaebpf: with marker attached first the chain runs $first"
[ "$after" = "$(pairs counter marker filter)" ] || fail "luaebpf: with marker attached after counter the chain runs $after"
[ "$last" = "$(pairs counter filter marker)" ] || fail "luaebpf: with marker attached with no place the chain runs $last"
[ "$before" = "$(pairs counter marker filter)" ] || fail "luaebpf: with marker attached before filter the chain runs $before"
ktap_pass "luaebpf: an attach places the programs on the device it adds, in their file's order"

# marker runs on $LUAEBPF_DEV with no place, and nothing named filter does
ids=$(luaebpf_attached)
output=$(lunatik run --dev="$LUAEBPF_DEV" --after="$FILTER" "$MARKER" 2>&1)
status=$?
kept=$(luaebpf_attached)
misused=$(lunatik run --dev="$LUAEBPF_DEV" --before="$MARKER" "$MARKER" 2>&1)
wrong=$?
left=$(luaebpf_attached)
halt "$MARKER" "$COUNTER"

[ "$status" -eq 1 ] && [ "$output" = "lunatik: $FILTER has no compiled program running" ] ||
	{ comment "$output"; fail "luaebpf: a place beside a script with nothing pinned exited $status"; }
[ -n "$ids" ] && [ "$kept" = "$ids" ] || fail "luaebpf: the refused place left programs '$kept', where '$ids' ran"
ktap_pass "luaebpf: a place beside a script with nothing pinned is refused before anything is touched"

[ "$wrong" -eq 2 ] && grep -qF "run cannot place $MARKER before or after itself" <<< "$misused" ||
	{ comment "$misused"; fail "luaebpf: a place beside the script itself exited $wrong"; }
[ "$left" = "$ids" ] || fail "luaebpf: the place beside itself left programs '$left', where '$ids' ran"
ktap_pass "luaebpf: a place beside the script itself exits 2 with the usage"

output=$(lunatik run --dev="$LUAEBPF_PEER" "$COUNTER" 2>&1)
[ -z "$output" ] || { comment "$output"; fail "luaebpf: the run on $LUAEBPF_PEER the place is measured against failed"; }
luaebpf_undone "a place beside a script with no program on the device leaves nothing" \
	marker 1 "^lunatik: couldn't attach $MARKER: $COUNTER has no program at $LUAEBPF_DEV's tcx ingress$" --dev="$LUAEBPF_DEV" --after="$COUNTER"
luaebpf_undone "a place on a device that is not there is refused as not found" \
	marker 1 "^lunatik: couldn't find device luaebpf-absent$" --dev=luaebpf-absent --after="$COUNTER"
luaebpf_undone "a place beside a script for an XDP program is refused as taking none" \
	alone 1 "^lunatik: couldn't attach alone: an XDP program takes no place" --dev="$LUAEBPF_DEV" --after="$COUNTER"
halt "$COUNTER"

output=$(lunatik run --dev="$LUAEBPF_DEV" "$COUNTER" 2>&1)
ids=$(luaebpf_attached)
refusal=$(lunatik run --dev="$LUAEBPF_DEV" --after="$COUNTER" "$SIDES" 2>&1)
status=$?
kept=$(luaebpf_attached)
pinned=$([ -d "$LUAEBPF_ROOT/sides" ] && echo "a pin root")
output="$output$(lunatik run --dev="$LUAEBPF_PEER" "$SIDES" 2>&1)"
unadded=$(lunatik attach --dev="$LUAEBPF_DEV" --after="$COUNTER" "$SIDES" 2>&1)
unmade=$?
left=$(luaebpf_attached)
added=$(ls "$LUAEBPF_ROOT/sides/"*"-$LUAEBPF_DEV-link" 2>/dev/null)
halt "$SIDES" "$COUNTER"
[ -z "$output" ] && [ -n "$ids" ] || { comment "$output"; fail "luaebpf: the run at ingress the place is measured against failed"; }
[ "$status" -eq 1 ] && grep -qxF "lunatik: couldn't attach $SIDES: $COUNTER has no program at $LUAEBPF_DEV's tcx egress" <<< "$refusal" ||
	{ comment "$refusal"; fail "luaebpf: a place beside a script at the other hook exited $status"; }
[ "$kept" = "$ids" ] && [ -z "$pinned" ] ||
	fail "luaebpf: the refused place left programs '$kept', where '$ids' ran, and ${pinned:-no pin root}"
ktap_pass "luaebpf: a place beside a script with no program at a hook is refused there and leaves nothing"

[ "$unmade" -eq 1 ] && grep -qxF "lunatik: couldn't attach $SIDES: $COUNTER has no program at $LUAEBPF_DEV's tcx egress" <<< "$unadded" ||
	{ comment "$unadded"; fail "luaebpf: an attach placed beside a script at the other hook exited $unmade"; }
[ "$left" = "$ids" ] && [ -z "$added" ] ||
	fail "luaebpf: the refused attach left programs '$left', where '$ids' ran, and the pins '$added'"
ktap_pass "luaebpf: an attach refused at a hook takes back the link it made at the other"

output=$(lunatik run --dev="$LUAEBPF_DEV" "$TWIN" 2>&1
	lunatik run --dev="$LUAEBPF_DEV" --before="$TWIN" "$SIDES" 2>&1)
inward=$(chain)
outward=$(chain "$LUAEBPF_DEV" egress)
halt "$SIDES" "$TWIN"

[ -z "$output" ] || { comment "$output"; fail "luaebpf: a run with a program at each hook placed beside another failed"; }
[ "$inward" = "sides:inward twin:inward " ] && [ "$outward" = "sides:outward twin:outward " ] ||
	fail "luaebpf: with sides before twin ingress runs $inward and egress $outward"
ktap_pass "luaebpf: a run with a program at each hook takes its place on each hook's chain"

luaebpf_undone "a place for an XDP program is refused and leaves nothing" \
	alone 1 "^lunatik: couldn't attach alone: an XDP program takes no place" --dev="$LUAEBPF_DEV" --first

check_dmesg
ktap_totals
[ $KTAP_FAIL -eq 0 ]

