#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests what `lunatik unload` waits for. A compiled program that calls the kernel Lua runtime holds
# luaxdp, and the kernel drops that hold after the takedown has returned. The rest of the unload
# usually takes longer than that, so the case makes the release late: a second pin holds the program
# until a second after the unload has removed every module it can.
#   - an unload whose program is released after every other module is gone still unloads luaxdp and
#     the core, and exits 0 with nothing printed
#   - so does an unload after a stop, whose own takedown finds no program
#   - an unload whose program the pin holds for good waits its 25 seconds, exits 0 with nothing
#     printed and leaves luaxdp loaded
#   - an unload while another process has /dev/lunatik open, which holds luadevice, exits 0 without
#     waiting
# Skips where the kernel publishes no BTF for luaxdp.
#
# Usage: sudo bash tests/luaebpf/release.sh

DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"
source "$DIR/common.sh"

HELD="$LUAEBPF_PINS/held"
MODULES=/sys/module/lunatik/holders
WAIT=25

LUAEBPF_RUNS="hold"
trap cleanup EXIT

# the unload has removed every module that nothing holds
settled() { [ ! -e /dev/lunatik ] && ! grep -qx 0 "$MODULES"/*/refcnt 2>/dev/null; }

# drops the pin that holds the program once the unload has removed what it can
release() {
	TRIES=300 awaited settled
	sleep 1
	rm -f "$HELD"
}

# the program of hold on the device, held by a second pin as well
held() {
	local output
	output=$(lunatik run --dev="$LUAEBPF_DEV" tests/luaebpf/hold 2>&1)
	[ -z "$output" ] || { comment "$output"; fail "luaebpf: the run of hold the unload is measured against failed"; }
	bpftool prog pin id "$(luaebpf_attached)" "$HELD" || fail "luaebpf: the case could not pin the program"
}

# late <title> [<command>...]: the unload that follows <command> leaves no module, its program released late
late() {
	local title="$1" output status left
	shift
	held
	"$@" || fail "luaebpf: $* failed"
	release &
	output=$(lunatik unload 2>&1)
	status=$?
	left=$(ls "$MODULES" 2>/dev/null | tr '\n' ' ')
	wait
	lunatik load || fail "luaebpf: the modules did not load again"

	[ "$status" -eq 0 ] && [ -z "$output" ] || { comment "$output"; fail "luaebpf: the unload${*:+ after $*} exited $status"; }
	[ -z "$left" ] || fail "luaebpf: the unload${*:+ after $*} left '$left'"
	ktap_pass "luaebpf: $title"
}

luaebpf_start 4 luaxdp
luaebpf_device || fail "luaebpf: the case could not create $LUAEBPF_DEV"
output=$(luaebpf_stage hold) || { comment "$output"; fail "luaebpf: hold.bpf.lua did not compile"; }

late "an unload waits for the module a program just taken down called"
late "an unload after a stop waits for the module the stopped program called" lunatik stop tests/luaebpf/hold

held
SECONDS=0
output=$(timeout $((2 * WAIT)) lunatik unload 2>&1)
status=$?
took=$SECONDS
left=$(ls "$MODULES" 2>/dev/null | tr '\n' ' ')
rm -f "$HELD"
lunatik unload
lunatik load || fail "luaebpf: the modules did not load again"

[ "$status" -eq 0 ] && [ -z "$output" ] || { comment "$output"; fail "luaebpf: the unload of a program held for good exited $status"; }
[ "$took" -ge "$WAIT" ] || fail "luaebpf: the unload of a program held for good took $took s"
grep -qw luaxdp <<< "$left" || fail "luaebpf: the unload of a program held for good left '$left'"
ktap_pass "luaebpf: an unload leaves the module a program still holds after its wait, and exits 0"

exec 5<> /dev/lunatik
SECONDS=0
output=$(lunatik unload 2>&1)
status=$?
took=$SECONDS
exec 5>&-
lunatik load || fail "luaebpf: the modules did not load again"

[ "$status" -eq 0 ] && [ -z "$output" ] || { comment "$output"; fail "luaebpf: the unload with the device open exited $status"; }
[ "$took" -lt "$WAIT" ] || fail "luaebpf: the unload with the device open took $took s"
ktap_pass "luaebpf: an unload with the device open in another process does not wait"

check_dmesg
ktap_totals
[ $KTAP_FAIL -eq 0 ]

