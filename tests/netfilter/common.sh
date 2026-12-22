#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Helpers for the netfilter tests that keep pings running from chosen CPUs, sourced after ../lib.sh.

LAST=$(sed 's/.*[-,]//' /sys/devices/system/cpu/online)
PINGS=()

unping() {
	[ ${#PINGS[@]} -eq 0 ] && return
	kill "${PINGS[@]}" 2>/dev/null
	wait "${PINGS[@]}" 2>/dev/null
	PINGS=()
}

# pings <cpu> <mark> <interval>: marked pings to $TARGET from that CPU until unping, bounded in case nothing ends them
pings() {
	taskset -c "$1" ping -q -w 60 -i "$3" -m "$2" $TARGET > /dev/null 2>&1 &
	PINGS+=($!)
}

# pings_everywhere <mark> <interval>: pings from every online CPU
pings_everywhere() {
	local cpu
	for cpu in $(seq 0 "$LAST"); do
		pings "$cpu" "$1" "$2" # taskset fails for one that is offline, which sends none
	done
}

# reports <title>...: each case the script reported
reports() {
	local title
	for title; do
		if passed "$title"; then ktap_pass "$title"; else ktap_fail "$title"; fi
	done
}

