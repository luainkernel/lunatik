#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests the per-CPU maps a program file declares, `map.percpu_hash` and `map.percpu_array`, which a
# program counts in with a lookup and an update, each CPU adding to its own value under the key.
#   - `bpftool prog loadall ... pinmaps` creates and pins each map as the per-CPU type its
#     constructor names
#   - the program, which adds 1 to one key of each map, runs pinned to every online CPU at once, a
#     known number of times on each, under BPF_PROG_TEST_RUN, which runs it with bottom halves off as
#     XDP runs; the values each CPU holds under the key, read back through the loader's lookup, sum
#     to that number times the CPUs, and no add is lost; skipped on a host with one CPU
#   - a `percpu_array` keyed by other than four bytes is refused at its line, as an array is
#
# Usage: sudo bash tests/luaebpf/percpu.sh

DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"
source "$DIR/common.sh"

trap cleanup EXIT

luaebpf_start 3

KEY=7 # the key the program adds to, KEY of percpu.bpf.lua
RUNS=100000

# the online CPUs, one a line, from the ranges the kernel lists
online() {
	local first last
	tr ',' '\n' < /sys/devices/system/cpu/online | while IFS=- read -r first last; do
		seq "$first" "${last:-$first}"
	done
}

output=$(luaebpf_compile percpu) || { comment "$output"; fail "luaebpf: percpu.bpf.lua did not compile"; }
output=$(luaebpf_loadall percpu) || { comment "$output"; fail "luaebpf: percpu.bpf.lua did not verify"; }
# each map whose pin does not show the per-CPU type it was declared
mistyped() {
	local map
	for map in hashed:percpu_hash indexed:percpu_array; do
		bpftool map show pinned "$LUAEBPF_MAPS/${map%%:*}" | grep -q "^[0-9]*: ${map#*:} " ||
			echo "${map%%:*} is not pinned as the ${map#*:} it was declared"
	done
}

output=$(mistyped)
if [ -n "$output" ]; then
	comment "$output"
	ktap_fail "luaebpf: each per-CPU map is created and pinned as the type it was declared"
else
	ktap_pass "luaebpf: each per-CPU map is created and pinned as the type it was declared"
fi

# the runs of counter on every online CPU at once, then the sum each map holds under the key, and
# what each CPU holds, or what went wrong
spread() {
	local cpu map
	for cpu in $(online); do
		taskset -c "$cpu" bpftool prog run pinned "$LUAEBPF_PINS/counter" \
			data_in "$LUAEBPF_WORK/packet.bin" repeat "$RUNS" > /dev/null 2>&1 &
	done
	wait
	for map in hashed indexed; do
		echo "$map $(lua5.5 "$LUAEBPF_SRC/percpu.host.lua" "$LUAEBPF_MAPS/$map" "$KEY" 2>&1)"
	done
}

cpus=$(online | wc -l)
if [ "$cpus" -lt 2 ] || ! command -v taskset > /dev/null; then
	ktap_skip "luaebpf: the host has one CPU, or no taskset"
else
	expected=$((RUNS * cpus))
	output=$(spread)
	sums=$(awk '{print $1, $2}' <<< "$output")
	[ "$sums" = "hashed $expected"$'\n'"indexed $expected" ] ||
		{ comment "$output"; fail "luaebpf: the adds on $cpus CPUs did not sum to $expected"; }
	ktap_pass "luaebpf: $RUNS adds on each of $cpus CPUs at once sum to $expected in each per-CPU map"
fi
rm -rf "$LUAEBPF_PINS"

printf '%s\n' 'local map = require("bpf.map")' 'local xdp = require("bpf.xdp")' \
	'local action = require("linux.xdp").action' \
	'local counts = map.percpu_array("counts", {key = "I8", value = "I8", entries = 4})' \
	'return xdp.program(function(_) return 0 end, {default = action.PASS})' > "$LUAEBPF_WORK/percpukey.bpf.lua"
luaebpf_refused percpukey "percpukey.bpf.lua:4: an array map is keyed by 4 bytes, not 8"

check_dmesg
ktap_totals
[ $KTAP_FAIL -eq 0 ]

