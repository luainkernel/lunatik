#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# KTAP helpers and lunatik test utilities.
# Source this file from each test script.

KTAP_COUNT=0
KTAP_PASS=0
KTAP_FAIL=0
KTAP_SKIP=0
KTAP_PLANNED=

# the core a result was produced against: a suite read without it can be measuring the
# module a failed build left installed
ktap_header() { echo "KTAP version 1"; echo "# core: $(cat /sys/module/lunatik/srcversion 2>/dev/null || echo "not loaded")"; }
ktap_plan()   { KTAP_PLANNED=$1; echo "1..$1"; }
ktap_pass()   { KTAP_COUNT=$((KTAP_COUNT+1)); KTAP_PASS=$((KTAP_PASS+1)); echo "ok $KTAP_COUNT $*"; }
ktap_fail()   { KTAP_COUNT=$((KTAP_COUNT+1)); KTAP_FAIL=$((KTAP_FAIL+1)); echo "not ok $KTAP_COUNT $*"; }
ktap_skip()   { KTAP_COUNT=$((KTAP_COUNT+1)); KTAP_SKIP=$((KTAP_SKIP+1)); echo "ok $KTAP_COUNT $* # SKIP"; }
ktap_totals() { echo "# Totals: pass:$KTAP_PASS fail:$KTAP_FAIL skip:$KTAP_SKIP"; [ "$KTAP_FAIL" -eq 0 ]; }

# skip_script <reason> ends the script skipped: each planned case not yet reported skips with the
# reason, or, before a plan, the one case of the plan it prints
skip_script() {
	[ -n "$KTAP_PLANNED" ] || { ktap_header; ktap_plan 1; }
	while [ "$KTAP_COUNT" -lt "$KTAP_PLANNED" ]; do ktap_skip "$1"; done
	ktap_totals
	exit 0
}

# A Lua error, or a kernel complaint a script's input should not be able to provoke;
# arm64 heads an oops with "Internal error:" or "Unable to handle kernel", and a debug trap nobody
# owns with the BRK line; x86 with "Oops:", "general protection" or "kernel BUG at".
# "BUG:", which heads a sleep in atomic context, is read as a word so that "DEBUG:" is not one.
KTAP_ERRORS='(\.lua:[0-9]+|\?:\?):|Lua warning:|WARNING:|UBSAN:|Internal error:|Unexpected kernel BRK|\bBUG:|Oops:|general protection|kernel BUG at|Unable to handle kernel'
# the kernel's half alone, for a log that carries a Lua error on purpose
KTAP_KERNEL_ERRORS=${KTAP_ERRORS#*Lua warning:|}
# A thread body raising a bare errno carries no position for the pattern above to match, and
# luathread spells its death and its three benign stops alike, so the level is what parts them.
KTAP_ERRORS_ERR='luathread: \['

mark_dmesg() { dmesg -C 2>/dev/null; }
dmesg_since() { dmesg; }
# check_dmesg [<ERE>]: the lines <ERE> matches are the ones the test provoked on purpose
check_dmesg() {
	local errs
	errs=$(dmesg_since | grep -E "$KTAP_ERRORS" || true)
	errs="$errs$(dmesg --level=err 2>/dev/null | grep -E "$KTAP_ERRORS_ERR" || true)"
	[ -n "$1" ] && errs=$(grep -vE "$1" <<< "$errs" || true)
	[ -z "$errs" ] && return 0
	ktap_fail "no Lua errors, kernel warnings or oopses"
	echo "# $errs"
	return 1
}

# passed <case>: tests.lib reports PASS and the name of each case that passed
passed() { dmesg_since | grep -qE "PASS[[:space:]]$1\$"; }

comment() { while IFS= read -r line; do echo "# $line"; done <<< "$1"; }

# polls a condition the kernel reaches on another task after the stimulus returns, a deferred
# callback or release: awaited <command...> runs it ten times a second, up to $TRIES times (50)
awaited() { for _ in $(seq "${TRIES:-50}"); do "$@" && return 0; sleep 0.1; done; return 1; }
# what several scripts await: dmesg_reaches <text> <n>, <n> lines of the log since mark_dmesg carry
# <text>; listens <-t|-u> <port>, a TCP or a UDP socket listens on <port>; gone <device>, no link has
# that name; wlan_listed, a wlan interface is, as mac80211_hwsim registers its radios once loaded
dmesg_reaches() { [ "$(dmesg_since | grep -cF "$1")" -ge "$2" ]; }
listens() { [ -n "$(ss -Hln "$1" "sport = :$2" 2>/dev/null)" ]; }
gone() { ! ip link show "$1" > /dev/null 2>&1; }
wlan_listed() { ip -br link show 2>/dev/null | grep -q wlan; }
# asleep <pid> <function>: the task sleeps in the kernel under <function>; wchan is 0 for a task
# preempted there, and read before the stack it may name an earlier sleep
asleep() { grep -qsF " $2+" "/proc/$1/stack" && [ "$(cat "/proc/$1/wchan")" != 0 ]; }

# a netdevsim device of one port, for a case on an offload veth has not: nsim_add <id> creates it,
# loading the module where it is not, nsim_port <id> names its port and nsim_del <id> undoes both
NSIM="/sys/bus/netdevsim"
NSIM_LOADED=0
nsim_port() { ls "$NSIM/devices/netdevsim$1/net/" 2>/dev/null; }
nsim_hasport() { [ -n "$(nsim_port "$1")" ]; }
nsim_add() {
	{ lsmod | grep -q "^netdevsim " || { modprobe netdevsim 2>/dev/null && NSIM_LOADED=1; }; } &&
		echo "$1 1" > "$NSIM/new_device" 2>/dev/null && awaited nsim_hasport "$1" || return 1
	udevadm settle 2>/dev/null # the port is renamed once udev reads it
	return 0
}
nsim_del() {
	[ -e "$NSIM/devices/netdevsim$1" ] && echo "$1" > "$NSIM/del_device"
	[ "$NSIM_LOADED" = 1 ] && modprobe -r netdevsim 2>/dev/null
}

# builds the C peer <source> into <binary>; fails where there is no gcc or it does not build
build_peer() { command -v gcc > /dev/null 2>&1 && gcc -O2 -o "$2" "$1" 2>/dev/null; }

# build_module <source> <directory> builds the kernel module <source> in <directory> against $BUILD, the
# running kernel's build tree; fails with the end of the build's log where it does not build
BUILD="/lib/modules/$(uname -r)/build"
build_module() {
	cp "$1" "$2/"
	echo "obj-m := $(basename "$1" .c).o" > "$2/Kbuild"
	make -C "$BUILD" M="$2" modules > "$2/build.log" 2>&1 || { comment "$(tail -5 "$2/build.log")"; return 1; }
}

# the host's byte order, little or big: od reads the bytes 01 00 as 1 only where the low byte comes first
host_order() { [ "$(printf '\001\000' | od -An -td2 | tr -d ' ')" = 1 ] && echo little || echo big; }

# KMALLOC_MAX_SIZE, the page size shifted by the largest page order, the last of the orders
# /proc/buddyinfo lists: kvmalloc takes a block past it from vmalloc whatever memory is free
kmalloc_max() { echo $(( $(getconf PAGESIZE) << ($(awk 'NR == 1 {print NF - 4}' /proc/buddyinfo) - 1) )); }

# counts how often a function runs: kprobe_place <group>/<event> <symbol> [r] arms a kprobe, or with
# r a probe on its return, in a tracing instance named for the group, and fails where tracing or the
# symbol is unavailable;
# kprobe_hits <group>/<event> reads its count from kprobe_profile, misses included, which is how
# the kernel counts a run inside another kprobe's handler; kprobe_order <group> prints the group's
# events on one line, in the order they ran; kprobe_remove <group>/<event>
# takes it down, and the instance with it once no event of the group is enabled there
TRACING="/sys/kernel/tracing"
kprobe_place() {
	local instance="$TRACING/instances/${1%%/*}"
	echo "${3:-p}:$1 $2" >> "$TRACING/kprobe_events" 2>/dev/null &&
		mkdir -p "$instance" 2>/dev/null && echo 1 > "$instance/events/$1/enable" 2>/dev/null
}
kprobe_hits() { awk -v event="${1#*/}" '$1 == event { print $2 + $3 }' "$TRACING/kprobe_profile"; }
kprobe_order() { grep -oE '[[:alnum:]_]+: \(' "$TRACING/instances/$1/trace" | tr -d ': (' | paste -sd' '; }
kprobe_remove() {
	local instance="$TRACING/instances/${1%%/*}"
	[ -d "$instance" ] && echo 0 > "$instance/events/$1/enable" 2>/dev/null && rmdir "$instance" 2>/dev/null
	grep -q ":$1 " "$TRACING/kprobe_events" 2>/dev/null && echo "-:$1" >> "$TRACING/kprobe_events"
}

# counts the skbs the kernel hands to a device's driver: xmit_place <instance> <filter> enables
# net_dev_start_xmit, for the events <filter> matches, in a tracing instance of that name, and fails
# where tracing or the event is unavailable; xmit_hits <instance> reads the count; xmit_remove
# <instance> takes the instance down
XMIT="events/net/net_dev_start_xmit"
xmit_place() {
	local instance="$TRACING/instances/$1"
	{ mkdir "$instance" && echo "$2" > "$instance/$XMIT/filter" && echo 1 > "$instance/$XMIT/enable"; } 2>/dev/null
}
xmit_hits() { grep -c "net_dev_start_xmit:" "$TRACING/instances/$1/trace"; }
xmit_remove() {
	local instance="$TRACING/instances/$1"
	[ -d "$instance" ] || return 0
	echo 0 > "$instance/$XMIT/enable" 2>/dev/null
	rmdir "$instance"
}

# the CLI in a pid namespace of its own, which holds none of the shell's pids: CLI=pidns before
# run_script or run_test runs the script's body from there
pidns() { unshare --pid --fork lunatik "$@"; }

# only in the initial pid namespace, whose inode is PROC_PID_INIT_INO, are the shell's pids the numbers
# task:pid() returns
initpidns() { [ "$(readlink /proc/self/ns/pid)" = "pid:[4026531836]" ]; }

# a script that fails reports its error on the output.
run_script() {
	local output
	output=$(${CLI:-lunatik} run "$@" 2>&1)
	[ -z "$output" ] && return 0
	ktap_fail "Lua error in script"
	comment "$output"
	ktap_totals
	exit 1
}

# Same, for suites that run several scripts and count each one.
run_test() {
	local output errs
	mark_dmesg
	output=$(${CLI:-lunatik} run "$@" 2>&1)
	errs=$(dmesg_since | grep -E "(^|\] )FAIL	|$KTAP_ERRORS" || true)
	[ -z "$output" ] && [ -z "$errs" ] && return 0

	[ -n "$output" ] && comment "$output"
	[ -n "$errs" ] && comment "$errs"
	return 1
}

# served_case <description> <command...> passes the case when the command succeeds, and fails it with what the command
# printed when it does not, except where that names an algorithm the kernel serves no provider of, the message
# tests/lib.lua's alloc raises for ENOENT: there the case skips
served_case() {
	local name=$1 output unserved
	shift
	if output=$("$@"); then
		ktap_pass "$name"
	elif unserved=$(grep -o -m 1 'the kernel serves no [^[:space:]]*' <<< "$output"); then
		ktap_skip "$name: $unserved"
	else
		[ -n "$output" ] && echo "$output"
		ktap_fail "$name"
	fi
}

# lacks <option>: the kernel's configuration, where it can be read, sets <option> neither y nor m
lacks() {
	local config
	config=$({ zcat /proc/config.gz || cat "/boot/config-$(uname -r)"; } 2>/dev/null)
	[ -n "$config" ] && ! grep -qE "^$1=[ym]\$" <<< "$config"
}

# lacking <option>...: prints the first of the options the kernel's configuration lacks, and fails where it lacks none
lacking() {
	local option
	for option; do
		lacks "$option" && echo "$option" && return 0
	done
	return 1
}

# a call refused with IRQs disabled: probe_refusal <case> <script> <prefix> runs the script in a
# hardirq runtime, whose pre handler on the personality syscall prints "<prefix>refused" when the
# call raises the refusal and "<prefix>" with anything else when it does not, makes the syscall with
# setarch, and passes the case when the handler only refused; skips without CONFIG_KPROBES or setarch
probe_refusal() {
	local name=$1 script=$2 prefix=$3 config refused other errs
	config=$({ zcat /proc/config.gz || cat "/boot/config-$(uname -r)"; } 2>/dev/null)
	if [ -n "$config" ] && ! grep -q '^CONFIG_KPROBES=y' <<< "$config"; then
		ktap_skip "$name: needs CONFIG_KPROBES"
	elif ! command -v setarch > /dev/null 2>&1; then
		ktap_skip "$name: needs setarch"
	elif run_test --context=hardirq "$script"; then
		setarch "$(uname -m)" -R true > /dev/null 2>&1
		lunatik stop "$script" 2>/dev/null
		refused=$(dmesg_since | grep -cF "${prefix}refused")
		other=$(dmesg_since | grep -F "$prefix" | grep -cvF "${prefix}refused")
		errs=$(dmesg_since | grep -E "$KTAP_ERRORS")
		if [ "$refused" -ge 1 ] && [ "$other" -eq 0 ] && [ -z "$errs" ]; then
			ktap_pass "$name"
		else
			[ -n "$errs" ] && comment "$errs"
			ktap_fail "$name: the handler's call was refused $refused times and went through $other times"
		fi
	else
		ktap_fail "$name"
	fi
}

# carries <module> <message>: the installed <module> holds <message> and is the one loaded, where one
# is: a case that would wedge the host on a build without its fix skips unless it does
carries() {
	local loaded="/sys/module/$1/srcversion"

	{ [ ! -e "$loaded" ] || [ "$(cat "$loaded")" = "$(modinfo -F srcversion "$1" 2> /dev/null)" ]; } &&
		grep -qaF "$2" "$(modinfo -n "$1" 2> /dev/null)" 2> /dev/null
}

# stops a spawned body as it waits: stopped_case <case> <script> <module> <prefix> <wait> <errno> writes
# <wait> to the Lua module installed at <module>, which <script> reads its wait from, spawns the script, stops
# it a second later, and passes the case when the script printed "<prefix><wait> <errno>"
stopped_case() {
	local name=$1 script=$2 module=$3 prefix=$4 wait=$5 errno=$6 output
	mark_dmesg
	echo "return \"$wait\"" > "$module"
	output=$(lunatik spawn "$script" 2>&1)
	sleep 1
	lunatik stop "$script" 2>/dev/null
	[ -z "$output" ] || comment "$output"
	if dmesg_since | grep -qF "$prefix$wait $errno"; then
		ktap_pass "$name"
	else
		comment "$(dmesg_since | grep -F "$prefix")"
		ktap_fail "$name"
	fi
}

# runs the CLI, keeping its status in $status, its stdout in $out and its stderr in $err
cli() {
	local errfile
	errfile=$(mktemp)
	out=$(lunatik "$@" 2>"$errfile")
	status=$?
	err=$(cat "$errfile")
	rm -f "$errfile"
}

# Each test script must define cleanup().
# fail <description> stops the script, calls cleanup, and exits non-zero.
fail() {
	ktap_fail "$*"
	echo "# FAIL: $*" >&2
	[ -z "${SCRIPT:-}" ] || lunatik stop "$SCRIPT" 2>/dev/null
	cleanup 2>/dev/null || true
	ktap_totals
	exit 1
}

# errname gives "unknown" for every errno without CONFIG_SYMBOLIC_ERRNAME, and the suites assert the names it gives
errnames() {
	local config
	config=$({ zcat /proc/config.gz || cat "/boot/config-$(uname -r)"; } 2>/dev/null)
	[ -z "$config" ] || grep -q '^CONFIG_SYMBOLIC_ERRNAME=y' <<< "$config"
}

if ! errnames; then
	suite=${0#*tests/}
	suite=${suite%.sh}
	skip_script "${suite%/run}: errno names need CONFIG_SYMBOLIC_ERRNAME"
fi

