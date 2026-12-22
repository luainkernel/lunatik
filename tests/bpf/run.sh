#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ashwani Kumar Kamal <ashwanikamal.im421@gmail.com>
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Runs all bpf tests and reports aggregated KTAP results.
#
# Creates pinned maps with bpftool (hash, array, lru_hash, queue, stack, a
# longest-prefix-match map keyed by an IPv4 prefix and one keyed by an IPv6 prefix,
# a second hash for the bpf.map layer, a hash of two entries that the full-map
# cases fill and a percpu hash for the unsupported-type check), seeds the first
# hash map, then exercises the bpf module API and the
# bpf.map layer from kernel Lua scripts: per-type coverage in process context,
# a softirq-runtime script, and a Lua-to-bpftool interop check.
#
# bpf/bigendian: bpftool reads, most significant byte first, the value bpf/map
# wrote through a struct codec whose field is marked bigendian. bpf/map reads
# it back through the same codec, which passes where both directions ignore the
# mark. A big-endian kernel stores the same bytes without the mark.
#
# bpf/probe/<type>, for a hash, an array, an LRU hash, a longest-prefix-match
# map, a queue, a stack and an array whose value holds a bpf_spin_lock, which
# spinlock.bpf.c declares: the body of a hardirq runtime, which runs with IRQs
# on, calls every method of the map that type takes and closes it, and the pre
# handler of a kprobe on the personality syscall, which setarch makes, sees the
# close raise "not allowed with IRQs disabled" and then calls each method on the
# map the refusal left open: a hardirq runtime takes its lock with
# spin_lock_irqsave for every callback. The update, remove and delete of a hash
# and an LRU hash, the update and delete of a longest-prefix-match map, the
# update of the array with the lock and the push, peek and pop of a queue and a
# stack raise the same there, since the probed CPU may hold a lock they take;
# every lookup and next and the update of an array of plain values go through.
# The maps stay pinned, so the handler's close is never their last reference, and
# the syscall runs under no lock of a map, so a module without a refusal runs the
# call there and fails the case. Skips without CONFIG_KPROBES or setarch, and the
# array with the lock without clang or BTF.
#
# Usage: sudo bash tests/bpf/run.sh

DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"

BPF_FS=/sys/fs/bpf
MAP=$BPF_FS/test_map
ARRAY_MAP=$BPF_FS/test_map_array
LRU_MAP=$BPF_FS/test_map_lru
TBL_MAP=$BPF_FS/test_map_tbl
PERCPU_MAP=$BPF_FS/test_map_percpu
QUEUE_MAP=$BPF_FS/test_map_queue
STACK_MAP=$BPF_FS/test_map_stack
FULL_MAP=$BPF_FS/test_map_full
LPM4_MAP=$BPF_FS/test_map_lpm4
LPM6_MAP=$BPF_FS/test_map_lpm6
SPINLOCK_PINS=$BPF_FS/test_map_spinlock
SOFTIRQ_SCRIPT=tests/bpf/map_softirq
PROBE_SCRIPT=tests/bpf/probe

bpftool map show > /dev/null 2>&1 || skip_script "bpf: bpftool unavailable"

# lookup_case <case> <map> <key> <value>: bpftool reads <value> under <key>, both in hex
lookup_case()
{
	if bpftool map lookup pinned "$2" key hex $3 | grep -q "$4"; then
		ktap_pass "$1"
	else
		ktap_fail "$1"
	fi
}

create_map() { bpftool map create "$@" > /dev/null || skip_script "bpf: cannot create pinned maps"; }

cleanup()
{
	lunatik stop "$SOFTIRQ_SCRIPT" 2>/dev/null
	lunatik stop "$PROBE_SCRIPT" 2>/dev/null
	rm -f "$MAP" "$ARRAY_MAP" "$LRU_MAP" "$TBL_MAP" "$PERCPU_MAP" "$QUEUE_MAP" "$STACK_MAP" "$FULL_MAP" \
		"$LPM4_MAP" "$LPM6_MAP"
	rm -rf "$SPINLOCK_PINS"
}

trap cleanup EXIT

cleanup

if ! mountpoint -q "$BPF_FS"; then
	mount -t bpf bpf "$BPF_FS"
fi

create_map "$MAP" type hash key 3 value 3 entries 128 name test_map
create_map "$ARRAY_MAP" type array key 4 value 4 entries 4 name test_array
create_map "$LRU_MAP" type lru_hash key 3 value 3 entries 128 name test_lru
create_map "$TBL_MAP" type hash key 4 value 4 entries 16 name test_tbl
create_map "$PERCPU_MAP" type percpu_hash key 3 value 3 entries 128 name test_percpu
create_map "$QUEUE_MAP" type queue key 0 value 3 entries 128 name test_queue
create_map "$STACK_MAP" type stack key 0 value 3 entries 128 name test_stack
create_map "$FULL_MAP" type hash key 4 value 4 entries 2 name test_full
# the kernel refuses a longest-prefix-match map without BPF_F_NO_PREALLOC, flag 1
create_map "$LPM4_MAP" type lpm_trie key 8 value 3 entries 128 name test_lpm4 flags 1
create_map "$LPM6_MAP" type lpm_trie key 20 value 3 entries 128 name test_lpm6 flags 1

bpftool map update pinned "$MAP" key hex 66 6f 6f value hex 62 61 72 || skip_script "bpf: cannot seed the pinned map"

TESTS="map_values array lru lpm queue stack map"
PROBE_TYPES="hash array lru_hash lpm_trie queue stack"
TOTAL=$(($(echo $TESTS $PROBE_TYPES | wc -w) + 4))

ktap_header
ktap_plan $TOTAL

for t in $TESTS; do
	if run_test "tests/bpf/$t"; then
		ktap_pass "bpf/$t"
	else
		ktap_fail "bpf/$t"
	fi
done

if run_test --context=softirq "$SOFTIRQ_SCRIPT"; then
	ktap_pass "bpf/map_softirq"
else
	ktap_fail "bpf/map_softirq"
fi
lunatik stop "$SOFTIRQ_SCRIPT" 2>/dev/null

for t in $PROBE_TYPES; do
	probe_refusal "bpf/probe/$t" "$PROBE_SCRIPT" "bpf probe $t: "
done

# bpftool map create gives a map no BTF, which a value with a bpf_spin_lock takes
if ! command -v clang > /dev/null 2>&1 || [ ! -f /sys/kernel/btf/vmlinux ]; then
	ktap_skip "bpf/probe/spinlock: needs clang and BTF"
elif ! make -s -C "$DIR" || ! mkdir "$SPINLOCK_PINS" ||
	! bpftool prog load "$DIR/spinlock.bpf.o" "$SPINLOCK_PINS/prog" pinmaps "$SPINLOCK_PINS"; then
	ktap_fail "bpf/probe/spinlock: the map cannot be pinned"
else
	probe_refusal "bpf/probe/spinlock" "$PROBE_SCRIPT" "bpf probe spinlock: "
fi

lookup_case "bpf/interop: bpftool reads Lua-written value" "$MAP" "61 62 63" "78 79 7a"
lookup_case "bpf/bigendian: bpftool reads the most significant byte first" "$TBL_MAP" "62 65 33 32" "01 02 03 04"

ktap_totals

