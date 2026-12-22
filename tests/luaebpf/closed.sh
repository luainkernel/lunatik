#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests that a script whose only part is its compiled program runs and stops with /dev/lunatik
# closed to writes, which a read-only file bound over it in a mount namespace of its own stands
# for: the loader pins, attaches, detaches and unpins in userspace, and no runtime runs for it. The
# script is loader.bpf.lua's object installed as bare, which has no kernel script, so the pair
# differs from tests/luaebpf/loader by that script alone.
#   - with the driver closed, the run pins the maps and the link and puts on the device the program
#     the link holds, records the program alone in the root, and registers no runtime
#   - with the driver closed, the stop exits 0 and takes the link, the maps and the root down, and
#     the program off the device
#   - with the driver closed, a second run redeploys, as a run with no runtime to refuse it does,
#     and a stop of the script once stopped exits 1, not running
#   - the script with a kernel script beside its object asks the driver: closed, its run exits 1,
#     the device refusing the write, and leaves nothing; open, it starts the runtime, and its stop
#     takes the runtime and the root down
#   - with the driver closed, the stop of bare whose object was removed under its run exits 0 and
#     takes the link, the maps and the root down: its root records no runtime, so the stop reads no
#     installed file to tell it so, and asks the driver nothing
#   - the root of loader with its record removed, as a lunatik that writes none leaves it, is the
#     driver's to answer: with the driver closed, the stop exits 1, the device refusing the write,
#     before it detaches anything, the root, the program and the runtime left as they were; open,
#     the stop takes the runtime, the root and the program down
#   - the root of bare with its record removed is the driver's to answer as well: with the driver
#     closed, a second run and a stop exit 1, the device refusing the write, with the live root and
#     program untouched; open, the run redeploys and records the program alone, so the stop that
#     follows, closed, exits 0 and takes the root down, and the stop of the root with no record
#     exits 0 with no runtime to stop and takes the root down
#   - with the driver closed, the stop of bare beside which a kernel script was installed under its
#     run exits 0 and takes the root down all the same: its root records the program alone, which
#     the stop reads in place of the installed files
#
# Usage: sudo bash tests/luaebpf/closed.sh

DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"
source "$DIR/common.sh"

# the kernel script of the case's own, which it installs under the run of bare
INSTALLED=$LUAEBPF_SCRIPTS/bare.lua
LUAEBPF_RUNS="bare loader"
DEVICE=/dev/lunatik
REFUSAL="$DEVICE: Read-only file system"
trap 'rm -f "$INSTALLED"; cleanup' EXIT

# the CLI with the driver closed to writes, in a mount namespace no other run shares
closed() {
	unshare --mount sh -c 'mount --bind -o ro "$0" "$1" && shift && exec lunatik "$@"' \
		"$LUAEBPF_WORK/closed" "$DEVICE" "$@"
}

rm -f "$INSTALLED"
luaebpf_start 8
luaebpf_device || fail "luaebpf: the case could not create $LUAEBPF_DEV"
output=$(luaebpf_stage loader) || { comment "$output"; fail "luaebpf: loader.bpf.lua did not compile"; }
cp "$LUAEBPF_OBJECTS/loader.bpf.o" "$LUAEBPF_OBJECTS/bare.bpf.o" || fail "luaebpf: the case could not install bare"
touch "$LUAEBPF_WORK/closed"
output=$(closed list 2>&1) && { comment "$output"; fail "luaebpf: the case could not close $DEVICE"; }
grep -qF "$REFUSAL" <<< "$output" || { comment "$output"; fail "luaebpf: the closed driver refused otherwise"; }

output=$(closed run --dev="$LUAEBPF_DEV" tests/luaebpf/bare 2>&1)
status=$?
pinned=$(ls "$LUAEBPF_ROOT/bare" 2>/dev/null | tr '\n' ' ')
linked=$(bpftool -j link show pinned "$LUAEBPF_ROOT/bare/loader-$LUAEBPF_DEV-link" 2>/dev/null | grep -oP '"prog_id":\K[0-9]+')
attached=$(luaebpf_attached)
listed=$(lunatik list)

[ "$status" -eq 0 ] && [ -z "$output" ] || { comment "$output"; fail "luaebpf: the closed run of bare exited $status"; }
[ "$pinned" = "counts loader-$LUAEBPF_DEV-link luaebpf_errors luaebpf_errors-lines lunatik-runtime " ] ||
	fail "luaebpf: the root of bare holds '$pinned'"
[ -n "$linked" ] && [ "$linked" = "$attached" ] ||
	fail "luaebpf: $LUAEBPF_DEV carries program '$attached', the pinned link holds '$linked'"
grep -qxF tests/luaebpf/bare <<< "$listed" && fail "luaebpf: a program with no kernel script registered a runtime"
ktap_pass "luaebpf: a program with no kernel script runs with the driver closed to writes"

output=$(closed stop tests/luaebpf/bare 2>&1)
status=$?
left=$(ls -d "$LUAEBPF_ROOT/bare" 2>/dev/null)
attached=$(luaebpf_attached)

[ "$status" -eq 0 ] && [ -z "$output" ] || { comment "$output"; fail "luaebpf: the closed stop of bare exited $status"; }
[ -z "$left" ] && [ -z "$attached" ] || fail "luaebpf: the closed stop left '$left' and program '$attached'"
ktap_pass "luaebpf: a program with no kernel script stops with the driver closed, its link and maps gone"

output=$(closed run --dev="$LUAEBPF_DEV" tests/luaebpf/bare 2>&1)
[ -z "$output" ] || { comment "$output"; fail "luaebpf: the run the redeploy is measured against failed"; }
first=$(luaebpf_attached)
again=$(closed run --dev="$LUAEBPF_DEV" tests/luaebpf/bare 2>&1)
ran=$?
second=$(luaebpf_attached)
lunatik stop tests/luaebpf/bare > /dev/null 2>&1
stopped=$(closed stop tests/luaebpf/bare 2>&1)
halted=$?

[ "$ran" -eq 0 ] && [ -z "$again" ] || { comment "$again"; fail "luaebpf: the closed redeploy of bare exited $ran"; }
[ -n "$second" ] && [ "$second" != "$first" ] ||
	fail "luaebpf: $LUAEBPF_DEV carries program '$second', where the first run left '$first'"
[ "$halted" -eq 1 ] && [ "$stopped" = "lunatik: tests/luaebpf/bare is not running" ] ||
	{ comment "$stopped"; fail "luaebpf: the closed stop of bare, stopped, exited $halted"; }
ktap_pass "luaebpf: with the driver closed, a second run redeploys and a stop of nothing fails, not running"

output=$(closed run --dev="$LUAEBPF_DEV" tests/luaebpf/loader 2>&1)
status=$?
left=$(luaebpf_residue loader)
started=$(lunatik run --dev="$LUAEBPF_DEV" tests/luaebpf/loader 2>&1)
listed=$(lunatik list)
stopped=$(lunatik stop tests/luaebpf/loader 2>&1)
halted=$?
residue=$(luaebpf_residue loader)

[ "$status" -eq 1 ] && grep -qF "$REFUSAL" <<< "$output" ||
	{ comment "$output"; fail "luaebpf: the closed run of loader exited $status"; }
[ -z "$left" ] || fail "luaebpf: the closed run of loader left$left"
[ -z "$started" ] && grep -qxF tests/luaebpf/loader <<< "$listed" ||
	{ comment "$started"; fail "luaebpf: the open run of loader registered no runtime"; }
[ "$halted" -eq 0 ] && [ -z "$residue" ] ||
	{ comment "$stopped"; fail "luaebpf: the stop of loader exited $halted, leaving$residue"; }
ktap_pass "luaebpf: a program with a kernel script runs and stops through the driver"

output=$(closed run --dev="$LUAEBPF_DEV" tests/luaebpf/bare 2>&1)
[ -z "$output" ] || { comment "$output"; fail "luaebpf: the run the removed object is measured against failed"; }
rm -f "$LUAEBPF_OBJECTS/bare.bpf.o"
output=$(closed stop tests/luaebpf/bare 2>&1)
status=$?
left=$(ls -d "$LUAEBPF_ROOT/bare" 2>/dev/null)
attached=$(luaebpf_attached)

[ "$status" -eq 0 ] && [ -z "$output" ] ||
	{ comment "$output"; fail "luaebpf: the closed stop of bare, its object removed, exited $status"; }
[ -z "$left" ] && [ -z "$attached" ] || fail "luaebpf: the closed stop of bare, its object removed, left '$left' and program '$attached'"
ktap_pass "luaebpf: a program with no kernel script whose object was removed under its run stops with the driver closed"

output=$(lunatik run --dev="$LUAEBPF_DEV" tests/luaebpf/loader 2>&1)
[ -z "$output" ] || { comment "$output"; fail "luaebpf: the run the root with no record is measured against failed"; }
rm -f "$LUAEBPF_ROOT/loader/lunatik-runtime" || fail "luaebpf: the case could not remove the record of loader"
first=$(luaebpf_attached)
refused=$(closed stop tests/luaebpf/loader 2>&1)
status=$?
pinned=$(ls "$LUAEBPF_ROOT/loader" 2>/dev/null | tr '\n' ' ')
attached=$(luaebpf_attached)
listed=$(lunatik list)
stopped=$(lunatik stop tests/luaebpf/loader 2>&1)
halted=$?
residue=$(luaebpf_residue loader)

[ "$status" -eq 1 ] && grep -qF "$REFUSAL" <<< "$refused" ||
	{ comment "$refused"; fail "luaebpf: the closed stop of a root with no record exited $status"; }
[ "$pinned" = "counts loader-$LUAEBPF_DEV-link luaebpf_errors luaebpf_errors-lines " ] && [ -n "$first" ] &&
	[ "$attached" = "$first" ] && grep -qxF tests/luaebpf/loader <<< "$listed" ||
	fail "luaebpf: the refused stop left '$pinned' and program '$attached' where the run attached '$first'"
[ "$halted" -eq 0 ] && [ -z "$stopped" ] && [ -z "$residue" ] ||
	{ comment "$stopped"; fail "luaebpf: the stop of a root with no record exited $halted, leaving$residue"; }
ktap_pass "luaebpf: the stop of a root with no record asks the driver, which takes its runtime down"

cp "$LUAEBPF_OBJECTS/loader.bpf.o" "$LUAEBPF_OBJECTS/bare.bpf.o" ||
	fail "luaebpf: the case could not install bare again"
output=$(closed run --dev="$LUAEBPF_DEV" tests/luaebpf/bare 2>&1)
[ -z "$output" ] ||
	{ comment "$output"; fail "luaebpf: the run the root of bare with no record is measured against failed"; }
rm -f "$LUAEBPF_ROOT/bare/lunatik-runtime" || fail "luaebpf: the case could not remove the record of bare"
first=$(luaebpf_attached)
refused=$(closed run --dev="$LUAEBPF_DEV" tests/luaebpf/bare 2>&1)
status=$?
kept=$(closed stop tests/luaebpf/bare 2>&1)
held=$?
pinned=$(ls "$LUAEBPF_ROOT/bare" 2>/dev/null | tr '\n' ' ')
attached=$(luaebpf_attached)
again=$(lunatik run --dev="$LUAEBPF_DEV" tests/luaebpf/bare 2>&1)
ran=$?
recorded=$(readlink "$LUAEBPF_ROOT/bare/lunatik-runtime")
second=$(luaebpf_attached)
stopped=$(closed stop tests/luaebpf/bare 2>&1)
halted=$?
left=$(ls -d "$LUAEBPF_ROOT/bare" 2>/dev/null)
output=$(closed run --dev="$LUAEBPF_DEV" tests/luaebpf/bare 2>&1)
rm -f "$LUAEBPF_ROOT/bare/lunatik-runtime"
ended=$(lunatik stop tests/luaebpf/bare 2>&1)
gone=$?
residue=$(luaebpf_residue bare)

[ "$status" -eq 1 ] && grep -qF "$REFUSAL" <<< "$refused" ||
	{ comment "$refused"; fail "luaebpf: the closed run over a root with no record exited $status"; }
[ "$held" -eq 1 ] && grep -qF "$REFUSAL" <<< "$kept" ||
	{ comment "$kept"; fail "luaebpf: the closed stop of bare's root with no record exited $held"; }
[ "$pinned" = "counts loader-$LUAEBPF_DEV-link luaebpf_errors luaebpf_errors-lines " ] && [ -n "$first" ] &&
	[ "$attached" = "$first" ] ||
	fail "luaebpf: the refused run and stop left '$pinned' and program '$attached' where the run attached '$first'"
[ "$ran" -eq 0 ] && [ -z "$again" ] && [ "$recorded" = luaebpf.loader ] && [ -n "$second" ] &&
	[ "$second" != "$first" ] ||
	{ comment "$again"; fail "luaebpf: the open run over a root with no record exited $ran, recording '$recorded'"; }
[ "$halted" -eq 0 ] && [ -z "$stopped" ] && [ -z "$left" ] ||
	{ comment "$stopped"; fail "luaebpf: the closed stop of the redeployed bare exited $halted, leaving '$left'"; }
[ -z "$output" ] && [ "$gone" -eq 0 ] && [ -z "$ended" ] && [ -z "$residue" ] ||
	{ comment "$output$ended"; fail "luaebpf: the open stop of bare's root with no record exited $gone, leaving$residue"; }
ktap_pass "luaebpf: a run and a stop of a program alone over a root with no record ask the driver"

output=$(closed run --dev="$LUAEBPF_DEV" tests/luaebpf/bare 2>&1)
[ -z "$output" ] ||
	{ comment "$output"; fail "luaebpf: the run the installed kernel script is measured against failed"; }
: > "$INSTALLED" || fail "luaebpf: the case could not install a kernel script for bare"
output=$(closed stop tests/luaebpf/bare 2>&1)
status=$?
left=$(ls -d "$LUAEBPF_ROOT/bare" 2>/dev/null)
attached=$(luaebpf_attached)
rm -f "$INSTALLED"

[ "$status" -eq 0 ] && [ -z "$output" ] ||
	{ comment "$output"; fail "luaebpf: the closed stop of bare, a kernel script installed, exited $status"; }
[ -z "$left" ] && [ -z "$attached" ] ||
	fail "luaebpf: the closed stop of bare, a kernel script installed, left '$left' and program '$attached'"
ktap_pass "luaebpf: a program alone stops with the driver closed though a kernel script was installed under its run"

check_dmesg
ktap_totals
[ $KTAP_FAIL -eq 0 ]

