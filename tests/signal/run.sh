#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Runs the signal tests and reports KTAP results.
#
# signal/kill: with a child sleeping in the background and a pid the shell has
# already reaped, kill(child, 0) finds the child and answers true,
# kill(reaped, 0) answers nil and ESRCH, a pid of 0, one past PID_MAX_LIMIT and
# one that would truncate to the child's, and a signal that would truncate to
# TERM, raise "out of bounds", and kill(child, TERM) answers true and signals
# the child, and the shell then sees the child end on SIGTERM.
# The truncation cases target the child on every build, so a module without
# the bound sends the child a signal and fails the case, never a stranger.
#
# The script runs from a CLI in a pid namespace of its own, which holds neither
# pid: kill reads a pid in the initial pid namespace, as task:pid() returns it,
# whichever task makes the call, and a module that reads it in the caller's
# answers ESRCH for the child and fails both cases. The shell has to run in the
# initial pid namespace, the only one whose pids are the ones kill reads, and
# the cases skip elsewhere or without pid namespaces.
#
# signal/softirq: a softirq runtime resumed past its body, the state a netfilter
# or XDP hook calls from, runs with bottom halves off and IRQs on, and there
# kill(1, 0) finds pid 1, where a refusal keyed on the context rather than on
# IRQs would raise.
#
# signal/probe: the body of a hardirq runtime, which runs with IRQs on, finds
# pid 1 with kill(1, 0), and the pre handler of a kprobe on the personality
# syscall, which setarch makes, sees the same call raise "not allowed with IRQs
# disabled": a hardirq runtime takes its lock with spin_lock_irqsave for every
# callback. Signal 0 never reaches the target's siglock, so a module without the
# refusal answers in the handler and fails the case rather than spinning on a
# siglock the CPU holds. Skips without CONFIG_KPROBES or setarch.
#
# signal/absent: kill(pid_max, TERM) answers nil and ESRCH. The signal is a real
# one, so the pid is one no new task can take, the value of
# /proc/sys/kernel/pid_max, below which alloc_pid allocates, and never a reaped
# one, which a stranger may hold by then. A task created before pid_max was
# lowered can still hold it: /proc/<pid_max> then exists, a thread's too, and the
# case skips. It skips outside the initial pid namespace as well, where /proc may
# show another namespace than the one kill reads the pid in.
#
# Usage: sudo bash tests/signal/run.sh

DIR="$(dirname "$(readlink -f "$0")")"
SCRIPT_KILL="tests/signal/kill"
SCRIPT_SOFTIRQ="tests/signal/softirq"
SCRIPT_PROBE="tests/signal/probe"
SCRIPT_ABSENT="tests/signal/absent"
PIDMOD="/lib/modules/lua/tests/signal/pids.lua"
PREFIX="signal probe: "

source "$DIR/../lib.sh"

cleanup() {
	for script in "$SCRIPT_KILL" "$SCRIPT_SOFTIRQ" "$SCRIPT_PROBE" "$SCRIPT_ABSENT"; do
		lunatik stop "$script" 2>/dev/null
	done
	rm -f "$PIDMOD"
	[ -n "${CHILD:-}" ] && kill -KILL "$CHILD" 2>/dev/null
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 5

if run_test "$SCRIPT_SOFTIRQ"; then
	ktap_pass "signal/softirq"
else
	ktap_fail "signal/softirq"
fi

probe_refusal "signal/probe" "$SCRIPT_PROBE" "$PREFIX"

PID_MAX=$(cat /proc/sys/kernel/pid_max)
echo "return {absent = $PID_MAX}" > "$PIDMOD"

if ! initpidns; then
	ktap_skip "signal/absent: needs to run in the initial pid namespace"
elif [ -e "/proc/$PID_MAX" ]; then
	ktap_skip "signal/absent: a task holds pid $PID_MAX, the value of pid_max"
elif run_test "$SCRIPT_ABSENT"; then
	ktap_pass "signal/absent"
else
	ktap_fail "signal/absent"
fi

if ! initpidns || ! unshare --pid --fork true 2>/dev/null; then
	ktap_skip "signal/kill: needs to run in the initial pid namespace and to create another"
	ktap_skip "signal/kill: the child ends on SIGTERM"
	ktap_totals
	exit 0
fi

sleep 30 &
CHILD=$!
true &
REAPED=$!
wait "$REAPED"
echo "return {child = $CHILD, reaped = $REAPED}" > "$PIDMOD"

if CLI=pidns run_test "$SCRIPT_KILL"; then
	ktap_pass "signal/kill"
else
	ktap_fail "signal/kill"
fi

wait "$CHILD"
status=$?
CHILD=
if [ "$status" -eq 143 ]; then
	ktap_pass "signal/kill: the child ends on SIGTERM"
else
	ktap_fail "signal/kill: the child ended with status $status, not 143"
fi

ktap_totals

