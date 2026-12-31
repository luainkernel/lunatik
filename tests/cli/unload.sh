#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# While another process has /dev/lunatik open, which holds luadevice:
#
# - unload exits 1 with nothing on stdout, naming on stderr the modules it left,
#   luadevice and lunatik, and does not sleep before it fails, since no program
#   can hold either: a stand-in sleep, first on the PATH, records any call;
# - reload, which finds them the installed build, exits 0 with nothing printed;
# - test exits 0 for a suite that passed, though its last unload leaves them.
#
# Usage: sudo bash tests/cli/unload.sh

SUITE="task"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	exec 5>&-
	lunatik load 2>/dev/null
	[ -z "$SLEEPER" ] || rm -rf "$SLEEPER"
}
trap cleanup EXIT
cleanup

SLEEPER=$(mktemp -d)
printf '#!/bin/sh\n: > "%s/slept"\n' "$SLEEPER" > "$SLEEPER/sleep"
chmod 755 "$SLEEPER/sleep"

ktap_header
ktap_plan 4

mark_dmesg

exec 5<> /dev/lunatik

PATH="$SLEEPER:$PATH" cli unload
[ "$status" -eq 1 ] && [ -z "$out" ] && [ "$err" = "lunatik: couldn't unload luadevice, lunatik: in use" ] ||
	fail "unload with the device open exited $status with '$out' on stdout and '$err' on stderr"
[ ! -e "$SLEEPER/slept" ] || fail "unload with the device open waited before it failed"
ktap_pass "unload with the device open names the modules it left and exits 1"

cli reload
[ "$status" -eq 0 ] && [ -z "$out" ] && [ -z "$err" ] ||
	fail "reload with the device open exited $status with '$out' on stdout and '$err' on stderr"
ktap_pass "reload with the device open exits 0"

cli test "$SUITE"
[ "$status" -eq 0 ] && [ -z "$err" ] ||
	fail "test $SUITE with the device open exited $status with '$err' on stderr"
ktap_pass "test with the device open exits 0 for a suite that passed"

check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

