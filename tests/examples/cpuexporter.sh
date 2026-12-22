#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Runs examples/cpuexporter/daemon over stand-ins for the cpu, thread and
# socket.unix modules, so what each sample reads is the test's and neither the
# host's CPUs nor the example's socket is touched. Each sample it serves must be
# a name, its labels and a value, with no timestamp after it. A CPU that goes
# offline between cpu.online() and cpu.stats(), as the daemon loads or in a
# scrape, is left out and the other CPUs are still served; one brought online
# after the last sample is left out of that scrape, since its counters run since
# boot, and reported in the next one over the time between the two.
#
# Usage: sudo bash tests/examples/cpuexporter.sh

SCRIPT="tests/examples/cpuexporter"
MODULE="lunatik_run"
CASES=(
	"a sample is a value with no timestamp"
	"a CPU gone offline as the daemon loads is left out"
	"a CPU gone offline during a scrape is left out"
	"a CPU brought online is reported from its second scrape"
)
DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" > /dev/null 2>&1
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan ${#CASES[@]}

[ -d "/sys/module/$MODULE" ] || skip_script "$MODULE not loaded"

mark_dmesg
run_script "$SCRIPT"

for name in "${CASES[@]}"; do
	if passed "$name"; then
		ktap_pass "cpuexporter: $name"
	else
		ktap_fail "cpuexporter: $name"
	fi
done

check_dmesg || { ktap_totals; exit 1; }

ktap_totals

