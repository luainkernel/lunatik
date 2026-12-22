#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# What the CLI answers with no runner started, and what it loads. A loader other
# than lunatik load, modprobe here, makes /dev/lunatik from lunatik, luarcu,
# luadevice and lunatik_run alone, and starts no runner:
#
# - list exits 0 with nothing printed, starts no runner and loads no luathread,
#   which lunatik.runner requires, and the same with the runner loaded by a chunk
#   that does not start it: a read of the driver answers true and no script;
# - run starts the runner, though luathread is not loaded, and its script is
#   listed;
# - unload with no runner started exits 0 with nothing printed and leaves no
#   Lunatik module loaded;
# - with no Lunatik module loaded, list exits 0 with nothing printed, a stop
#   exits 1, not running, and neither loads one.
#
# Usage: sudo bash tests/cli/modprobe.sh

SCRIPT="tests/cli/idle"
DRIVER="lunatik luadevice lunatik_run"
DEVICE="/dev/lunatik"
EMPTY=$'true\t'

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	lunatik load 2>/dev/null
	lunatik stop "$SCRIPT" 2>/dev/null
}
trap cleanup EXIT
cleanup

# from no Lunatik module loaded, modprobe makes /dev/lunatik with the driver's modules and not luathread
driver() {
	lunatik unload || fail "the modules did not unload"
	modprobe -a $DRIVER || fail "modprobe did not load $DRIVER"
	[ -c /dev/lunatik ] && [ ! -d /sys/module/luathread ] ||
		fail "modprobe of $DRIVER made no /dev/lunatik or loaded luathread"
}

# fails unless list exits 0 with nothing printed and a read of the driver answers true and no script
idle() {
	cli list
	[ "$status" -eq 0 ] && [ -z "$out" ] && [ -z "$err" ] ||
		fail "list with $1 exited $status with '$out' on stdout and '$err' on stderr"
	reply=$(cat "$DEVICE")
	[ "$reply" = "$EMPTY" ] || fail "a read of the driver with $1 answered '$reply'"
}

ktap_header
ktap_plan 5

mark_dmesg

driver
idle "no runner loaded"
[ ! -d /sys/module/luathread ] || fail "list loaded luathread"
modprobe luathread || fail "modprobe did not load luathread"
exec 3<> "$DEVICE"
printf 'require("lunatik.runner")' >&3
reply=$(cat <&3)
exec 3<&-
[ "$reply" = "$EMPTY" ] || fail "a chunk that loads the runner replied '$reply'"
idle "a runner loaded and not started"
ktap_pass "list with no runner started exits 0 with nothing printed, starts none and loads no module"

driver
cli run "$SCRIPT"
[ "$status" -eq 0 ] && [ -z "$out" ] && [ -z "$err" ] ||
	fail "run with luathread not loaded exited $status with '$out' on stdout and '$err' on stderr"
lunatik list | grep -qxF "$SCRIPT" || fail "a script run with luathread not loaded is not listed"
lunatik stop "$SCRIPT" || fail "a script run with luathread not loaded did not stop"
ktap_pass "run with luathread not loaded starts the runner and the script"

driver
cli unload
[ "$status" -eq 0 ] && [ -z "$out" ] && [ -z "$err" ] && [ ! -d /sys/module/lunatik ] ||
	fail "unload with no runner started exited $status with '$err' on stderr, or left the core loaded"
ktap_pass "unload with no runner started exits 0 and leaves no module loaded"

cli list
[ "$status" -eq 0 ] && [ -z "$out" ] && [ -z "$err" ] ||
	fail "list with no module loaded exited $status with '$out' on stdout and '$err' on stderr"
cli stop "$SCRIPT"
[ "$status" -eq 1 ] && [ -z "$out" ] && [ "$err" = "lunatik: $SCRIPT is not running" ] ||
	fail "a stop with no module loaded exited $status with '$out' on stdout and '$err' on stderr"
[ ! -d /sys/module/lunatik ] || fail "list or stop loaded the core"
ktap_pass "with no module loaded, list prints nothing and a stop fails, not running, and neither loads one"

check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

