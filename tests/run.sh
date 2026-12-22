#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Runs all lunatik test suites.
#
# Usage: sudo bash tests/run.sh

DIR="$(dirname "$(readlink -f "$0")")"
TOTAL_PASS=0
TOTAL_FAIL=0
TOTAL_SKIP=0

run_suite() {
	local output failed=$TOTAL_FAIL
	output=$(bash "$1")
	local ret=$?
	echo "$output"
	while IFS= read -r totals; do
		TOTAL_PASS=$((TOTAL_PASS + $(echo "$totals" | grep -oP 'pass:\K[0-9]+' || echo 0)))
		TOTAL_FAIL=$((TOTAL_FAIL + $(echo "$totals" | grep -oP 'fail:\K[0-9]+' || echo 0)))
		TOTAL_SKIP=$((TOTAL_SKIP + $(echo "$totals" | grep -oP 'skip:\K[0-9]+' || echo 0)))
	done < <(echo "$output" | grep "^# Totals:")
	if [ $ret -ne 0 ] && [ $TOTAL_FAIL -eq $failed ]; then
		echo "# FAIL: $1 exited $ret with no failure counted"
		TOTAL_FAIL=$((TOTAL_FAIL + 1))
	fi
}

run_suite "$DIR/monitor/run.sh"
run_suite "$DIR/thread/run.sh"
run_suite "$DIR/task/run.sh"
run_suite "$DIR/cpu/run.sh"
run_suite "$DIR/signal/run.sh"
run_suite "$DIR/runtime/run.sh"
run_suite "$DIR/socket/run.sh"
run_suite "$DIR/netlink/run.sh"
run_suite "$DIR/netfilter/run.sh"
run_suite "$DIR/skb/run.sh"
run_suite "$DIR/rcu/run.sh"
run_suite "$DIR/set/run.sh"
run_suite "$DIR/data/run.sh"
run_suite "$DIR/device/run.sh"
run_suite "$DIR/control/run.sh"
run_suite "$DIR/cli/run.sh"
run_suite "$DIR/lockdown/run.sh"
run_suite "$DIR/fifo/run.sh"
run_suite "$DIR/completion/run.sh"
run_suite "$DIR/struct/run.sh"
run_suite "$DIR/bpf/run.sh"
run_suite "$DIR/xdp/run.sh"
run_suite "$DIR/tc/run.sh"
run_suite "$DIR/scx/run.sh"
run_suite "$DIR/crypto/run.sh"
run_suite "$DIR/darken/run.sh"
run_suite "$DIR/io/run.sh"
run_suite "$DIR/linux/run.sh"
run_suite "$DIR/lua/run.sh"
run_suite "$DIR/luac/run.sh"
run_suite "$DIR/luaebpf/run.sh"
run_suite /usr/local/share/luaebpf/tests/run.sh # the compiler's, which luaebpf's Makefile installs
run_suite "$DIR/probe/run.sh"
run_suite "$DIR/hid/run.sh"
run_suite "$DIR/notifier/run.sh"
run_suite "$DIR/fsnotify/run.sh"
run_suite "$DIR/install/run.sh"
run_suite "$DIR/dmesg/run.sh"
run_suite "$DIR/totals/run.sh"
run_suite "$DIR/examples/run.sh"

echo ""
echo "# Grand Totals: pass:$TOTAL_PASS fail:$TOTAL_FAIL skip:$TOTAL_SKIP"
[ $TOTAL_FAIL -eq 0 ]

