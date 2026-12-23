#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Runs rcu regression tests and reports aggregated KTAP results.
#
# foreach_values: rcu.foreach() hands the callback each boolean, integer and object a
# table holds, alone and mixed in one table, and does not visit a deleted entry.
#
# foreach_foreign: rcu.foreach() refuses an object of another class.
#
# index_whole: an index matches the whole key. On a one-bucket table, a prefix of a
# stored key reads nil and an assignment to it adds an entry instead of replacing the
# longer one, the empty key reads nil until it is set, and two keys alike up to an
# embedded NUL are told apart.
#
# foreach_next: rcu.foreach() walks inside an SRCU read-side critical section and skips an
# entry a writer unlinked under it. On a one-bucket table a callback that removes the
# other entries is called once, one that replaces them is never handed a value they
# lost, and one that adds an entry is called for the three the table had; a key with an embedded NUL reaches the callback whole; an error the
# callback raises is rcu.foreach()'s, with no visit after it; one that returns false
# and true in turn is called for all three; and a table nothing but
# the call holds is visited whole through a collection the callback forces.
#
# foreach_grace: the callback removes the other entries and sleeps past a grace
# period; the walk ends with that visit (foreach_grace.sh, skipped on a module
# without luarcu_freeentry).
#
# bounds: rcu.table() takes its bucket count from Lua and sizes the object's private
# with it. It accepts the counts it serves, defaults to a usable table, and refuses
# zero (roundup_pow_of_two() is undefined there), a negative, and the counts whose
# byte size wraps; a count it can size but no allocator serves is the allocator's
# memory error, with no kernel warning behind it. A key under LUARCU_MAXKEY bytes
# is stored and one at it is out of bounds where it arrives, not a memory error.
#
# cycle: storing an rcu.table raises ELOOP when it is the table it is stored in or holds
# that table, directly, through others or as lunatik._ENV, and leaves the table as it
# was; a table that reaches others but not that one is stored. An entry overwritten
# with a table, or whose table is replaced, deleted or overwritten with an integer,
# counts what it holds after the store. The walk takes LUARCU_MAXWALK tables that hold
# tables and refuses one more, a table that holds none is not counted, and one held
# under several keys is counted once.
#
# synchronize: rcu.synchronize() returns nothing in a process runtime, from the script's
# body and from the callback of rcu.foreach(), and raises the runtime context mismatch in a
# softirq and in a hardirq runtime. The refused call is made from a script body, where a
# build without the refusal waits and fails the case, and never from a callback, where it
# would hang the host. That the wait waits is tests/netfilter/synchronize.sh's.
#
# Usage: sudo bash tests/rcu/run.sh

DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"

TESTS="foreach_values foreach_foreign bounds index_whole foreach_next cycle synchronize"
TOTAL=$(echo $TESTS | wc -w)

cleanup() {
	for t in $TESTS; do
		lunatik stop "tests/rcu/$t" 2>/dev/null
	done
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan $TOTAL

for t in $TESTS; do
	if run_test "tests/rcu/$t"; then
		ktap_pass "rcu/$t"
	else
		ktap_fail "rcu/$t"
	fi
done

RESULT=0
ktap_totals || RESULT=1

echo ""
bash "$DIR/foreach_sync.sh" || RESULT=1

echo ""
bash "$DIR/newobject_oom.sh" || RESULT=1

echo ""
bash "$DIR/bigtable_free.sh" || RESULT=1
echo ""
bash "$DIR/entry_release.sh" || RESULT=1
echo ""
bash "$DIR/object_grace.sh" || RESULT=1
echo ""
bash "$DIR/foreach_grace.sh" || RESULT=1
echo ""
bash "$DIR/cycle_release.sh" || RESULT=1
echo ""
bash "$DIR/foreach_overflow.sh" || RESULT=1
echo ""
bash "$DIR/srcu_init.sh" || RESULT=1
exit $RESULT

