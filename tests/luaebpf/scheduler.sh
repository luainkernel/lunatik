#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ashwani Kumar Kamal <ashwanikamal.im421@gmail.com>
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests `lunatik run` on a compiled sched_ext scheduler, the struct_ops path the
# C schedulers of tests/scx do not reach: they register an object clang built,
# this one the object luaebpf wrote. The program file declares the minimal
# scheduler bpf.scx writes, a name and an init callback that returns 0.
#   - the scheduler compiles, and a run with no device registers it: the link
#     register pins sits under the script's root, sched_ext reports the scheduler
#     enabled, and, with no kernel script beside it, no runtime is registered;
#     the stop unregisters it, sched_ext reports it disabled again, and the root
#     is gone
#   - a run with --dev is refused naming the option, before anything is created,
#     the way a program that needs a device is refused a missing one (notarget.sh)
#
# It also covers what the compiler refuses a scheduler program file, which needs
# only the kernel's `sched_ext_ops` in the BTF, not a disabled scheduler to
# register against, so no C scheduler of tests/scx reaches these: two schedulers
# in one file, a name that is not a C identifier, a callback that takes an
# argument, a map or scheduler name declared twice, a call into a kernel Lua
# runtime from a callback that holds no context, and a file that mixes a
# scheduler with a device program in either order; and that a callback which may
# stop compiles rather than crashing the compiler, returning -1 where it stops.
#
# The loader refuses libbpf older than 1.2.0, which cannot provide the persistent
# struct_ops link. On such a build, the refusal is tested and registration skips.
# These skip on a kernel without sched_ext (its kset is /sys/kernel/sched_ext),
# where the compiler's read of the kernel's `sched_ext_ops` has nothing to read
# so no scheduler program file compiles, and the register case also skips while
# another sched_ext scheduler is enabled.
#
# Usage: sudo bash tests/luaebpf/scheduler.sh

DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"
source "$DIR/common.sh"

LUAEBPF_RUNS="scheduler"
SCHED=/sys/kernel/sched_ext
# the struct_ops map takes the scheduler's name, and the link register pins is named for it
LINK=luaebpfmin-link
trap cleanup EXIT

luaebpf_start 11

# the scheduler's state, which register and the stop reach on another task
sched_is() { [ "$(cat "$SCHED/state" 2>/dev/null)" = "$1" ]; }

[ -d "$SCHED" ] || skip_script "luaebpf: the kernel has no sched_ext"

# the compile-time refusals: each writes a scheduler program file and asserts the message, the
# non-zero exit and that no object is left, as refuse.sh does for the phase-1 subset. They need
# only sched_ext_ops in the BTF, which the kset above vouches for, so they run before the register
# gate, where a scheduler another test enabled would otherwise skip them.
# screfused <name> <message> <source>
screfused() {
	printf '%s\n' "$3" > "$LUAEBPF_WORK/$1.bpf.lua"
	luaebpf_refused "$1" "$2"
}

screfused onescheduler "a program file declares one scheduler" \
'local scx = require("bpf.scx")
scx.scheduler{name = "one", init = function() return 0 end}
return scx.scheduler{name = "two", init = function() return 0 end}'

screfused schedulername "a scheduler name is a C identifier, not 'bad-name'" \
'local scx = require("bpf.scx")
return scx.scheduler{name = "bad-name", init = function() return 0 end}'

screfused callbackarg "a scheduler callback takes no argument yet" \
'local scx = require("bpf.scx")
return scx.scheduler{name = "witharg", init = function(task) return 0 end}'

screfused declaredtwice "'collide' is declared twice" \
'local scx = require("bpf.scx")
local map = require("bpf.map")
map.array("collide", {key = "I4", value = "I8", entries = 1})
return scx.scheduler{name = "collide", init = function() return 0 end}'

screfused callruntime "a call into the runtime passes the context, which the program's parameter does not hold" \
'local scx = require("bpf.scx")
local lunatik = require("lunatik")
local limits = lunatik.runtime("limits")
return scx.scheduler{name = "callruntime", init = function()
	local v = limits:run(1)
	if v then return -1 end
	return 0
end}'

screfused schedulerthendevice "xdp.program's file declares a scheduler" \
'local scx = require("bpf.scx")
local xdp = require("bpf.xdp")
local action = require("linux.xdp").action
scx.scheduler{name = "sched", init = function() return 0 end}
return xdp.program(function(_) return action.PASS end, {default = action.PASS})'

screfused devicethenscheduler "scx.scheduler's file declares a device program" \
'local scx = require("bpf.scx")
local xdp = require("bpf.xdp")
local action = require("linux.xdp").action
xdp.program(function(_) return action.PASS end, {name = "dev", default = action.PASS})
return scx.scheduler{name = "sched", init = function() return 0 end}'

# a callback that may stop compiles rather than crashing the compiler: the review found a map read
# and a division crashed it, because a scheduler callback had no error verdict to lower a stop to.
printf '%s\n' 'local scx = require("bpf.scx")
local map = require("bpf.map")
local m = map.array("counts", {key = "I4", value = "I8", entries = 1})
return scx.scheduler{name = "stopper", init = function()
	local v = m[0]
	if v then
		return 10 // v
	end
	return 0
end}' > "$LUAEBPF_WORK/stopper.bpf.lua"
if output=$(luaebpf_written stopper 2>&1) && [ -e "$LUAEBPF_WORK/stopper.bpf.o" ]; then
	ktap_pass "luaebpf: a scheduler callback that may stop compiles"
else
	comment "$output"
	ktap_fail "luaebpf: a scheduler callback that may stop compiles"
fi

sched_is disabled || skip_script "luaebpf: another sched_ext scheduler is enabled"

output=$(luaebpf_stage scheduler) || { comment "$output"; fail "luaebpf: scheduler.bpf.lua did not compile"; }

# pkg-config reports the libbpf used to build the loader, whose runtime version API is checked by
# luaebpf.loader before it opens any object.
command -v pkg-config >/dev/null || skip_script "luaebpf: pkg-config is needed to read the loader's libbpf version"
version=$(pkg-config --modversion libbpf 2>/dev/null)
[ -n "$version" ] || skip_script "luaebpf: pkg-config cannot read the loader's libbpf version"
minimum=$(printf '%s\n1.2.0\n' "$version" | sort -V | head -1)

if [ "$minimum" != 1.2.0 ]; then
	ktap_skip "luaebpf: scheduler registration needs libbpf 1.2.0"
	luaebpf_undone "libbpf older than 1.2.0 is refused before loading" \
		scheduler 1 'needs libbpf 1\.2\.0'
	ktap_skip "luaebpf: --dev refusal is behind the minimum libbpf check"
	check_dmesg
	ktap_totals
	exit $?
fi

# the register path: no device, a link pinned, the scheduler enabled, and no runtime
mark_dmesg
output=$(lunatik run tests/luaebpf/scheduler 2>&1)
status=$?
awaited sched_is enabled
state=$(cat "$SCHED/state" 2>/dev/null)
pinned=$(ls "$LUAEBPF_ROOT/scheduler" 2>/dev/null | tr '\n' ' ')
listed=$(lunatik list)
stopped=$(lunatik stop tests/luaebpf/scheduler 2>&1)
halted=$?
awaited sched_is disabled
after=$(cat "$SCHED/state" 2>/dev/null)
left=$(ls -d "$LUAEBPF_ROOT/scheduler" 2>/dev/null)

[ "$status" -eq 0 ] && [ -z "$output" ] || { comment "$output"; fail "luaebpf: the run of scheduler exited $status"; }
[ "$pinned" = "luaebpfmin $LINK " ] || fail "luaebpf: the scheduler root holds '$pinned'"
[ "$state" = enabled ] || { comment "$(dmesg_since | grep -F sched_ext | tail -5)"; fail "luaebpf: sched_ext reports '$state', not enabled"; }
grep -qxF tests/luaebpf/scheduler <<< "$listed" && fail "luaebpf: a scheduler with no kernel script registered a runtime"
[ "$halted" -eq 0 ] && [ -z "$left" ] || { comment "$stopped"; fail "luaebpf: the stop exited $halted, leaving '$left'"; }
[ "$after" = disabled ] || fail "luaebpf: the stop left sched_ext '$after', not disabled"
ktap_pass "luaebpf: a scheduler compiles and registers with no device, and the stop unregisters it"
ktap_skip "luaebpf: libbpf is at least 1.2.0; the older-version refusal needs an older build"

# the refusal path: a scheduler takes no device, so a --dev is refused before anything is created
luaebpf_undone "a scheduler with --dev is refused naming the option" \
	scheduler 2 'is a scheduler and takes no device' --dev="$LUAEBPF_DEV"

check_dmesg
ktap_totals
[ $KTAP_FAIL -eq 0 ]

