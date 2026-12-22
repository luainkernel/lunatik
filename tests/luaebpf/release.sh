#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests what `lunatik unload` does about luaxdp, which a compiled program that calls the kernel Lua
# runtime holds until RCU callbacks its takedown queued have run. Only a kernel booted with lazy RCU
# on offloaded CPUs runs them later than the unload reaches luaxdp, so the first two cases count the
# waits for them, by a kprobe on the rcutree.do_rcu_barrier parameter's setter.
#   - an unload that takes the program down waits twice, once for each callback of a release, leaves
#     no module loaded and exits 0 with nothing printed
#   - so does an unload after a stop, whose own takedown finds no program
#   - an unload whose program is freed only once luaxdp and the modules it uses are all that is left
#     tries again, leaves no module loaded and exits 0 with nothing printed; a second pin, dropped
#     then, makes the release late
#   - an unload whose program that pin holds for good leaves luaxdp, and exits 1 naming every
#     module it left
# The first two skip where the kernel has no rcutree.do_rcu_barrier, v6.6, or refuses the kprobe, and
# all of them where it publishes no BTF for luaxdp.
#
# Usage: sudo bash tests/luaebpf/release.sh

DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"
source "$DIR/common.sh"

HELD="$LUAEBPF_PINS/held"
MODULES=/sys/module/lunatik/holders
WAITS="lunatik_unload/param_set_do_rcu_barrier"

LUAEBPF_RUNS="hold"
trap 'kprobe_remove "$WAITS"; cleanup' EXIT
kprobe_remove "$WAITS"

run_hold() {
	local output
	output=$(lunatik run --dev="$LUAEBPF_DEV" tests/luaebpf/hold 2>&1)
	[ -z "$output" ] || { comment "$output"; fail "luaebpf: the run of hold the unload is measured against failed"; }
}

run_held() {
	run_hold
	bpftool prog pin id "$(luaebpf_attached)" "$HELD" || fail "luaebpf: the case could not pin the program"
}

# the unload has removed every module that nothing holds
settled() { [ ! -e /dev/lunatik ] && ! grep -qx 0 "$MODULES"/*/refcnt 2>/dev/null; }

# frees the program once an unload that does not try again has had the time to fail
release() {
	TRIES=300 awaited settled
	sleep 0.3
	rm -f "$HELD"
	# lazy RCU may hold each callback of the release for longer than the unload waits
	for _ in 1 2; do echo 1 > /sys/module/rcutree/parameters/do_rcu_barrier; done 2>/dev/null
}

# waits <title> [<command>...]: the unload that follows <command> waits twice and leaves no module
waits() {
	local title="$1" left hits
	shift
	kprobe_place "$WAITS" param_set_do_rcu_barrier ||
		{ ktap_skip "luaebpf: $title (no kprobe on rcutree.do_rcu_barrier's setter)"; return; }
	run_hold
	"$@" || fail "luaebpf: $* failed"
	cli unload
	left=$(ls "$MODULES" 2>/dev/null | tr '\n' ' ')
	hits=$(kprobe_hits "$WAITS")
	kprobe_remove "$WAITS"
	lunatik load || fail "luaebpf: the modules did not load again"

	[ -z "$left" ] || fail "luaebpf: the unload${*:+ after $*} left '$left'"
	[ "$status" -eq 0 ] && [ -z "$out" ] && [ -z "$err" ] ||
		fail "luaebpf: the unload${*:+ after $*} exited $status with '$out' on stdout and '$err' on stderr"
	[ "$hits" -eq 2 ] || fail "luaebpf: the unload${*:+ after $*} waited $hits times for the kernel's release"
	ktap_pass "luaebpf: $title"
}

luaebpf_start 5 luaxdp
luaebpf_device || fail "luaebpf: the case could not create $LUAEBPF_DEV"
output=$(luaebpf_stage hold) || { comment "$output"; fail "luaebpf: hold.bpf.lua did not compile"; }

waits "an unload waits for the module a program just taken down called"
waits "an unload after a stop waits for the module the stopped program called" lunatik stop tests/luaebpf/hold

run_held
release &
cli unload
left=$(ls "$MODULES" 2>/dev/null | tr '\n' ' ')
wait
lunatik load || fail "luaebpf: the modules did not load again"

[ -z "$left" ] || fail "luaebpf: the unload whose program was freed late left '$left'"
[ "$status" -eq 0 ] && [ -z "$out" ] && [ -z "$err" ] ||
	fail "luaebpf: the unload whose program was freed late exited $status with '$out' on stdout and '$err' on stderr"
ktap_pass "luaebpf: an unload tries again for the module of a program freed late"

run_held
cli unload
left=$(ls "$MODULES" 2>/dev/null | tr '\n' ',' | sed 's/,/, /g')
rm -f "$HELD"
lunatik unload
lunatik load || fail "luaebpf: the modules did not load again"

grep -qw luaxdp <<< "$left" || fail "luaebpf: the unload of a program held for good left '$left'"
[ "$status" -eq 1 ] && [ -z "$out" ] && [ "$err" = "lunatik: couldn't unload ${left}lunatik: in use" ] ||
	fail "luaebpf: the unload of a program held for good exited $status with '$out' on stdout and '$err' on stderr"
ktap_pass "luaebpf: an unload that leaves the module a program holds names it and exits 1"

check_dmesg && ktap_pass "luaebpf: no Lua errors, kernel warnings or oopses"
ktap_totals
[ $KTAP_FAIL -eq 0 ]

