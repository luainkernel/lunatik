#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests that a script whose only part is its compiled program runs and stops with /dev/lunatik
# closed to writes: the loader pins, attaches, detaches and unpins in userspace, and a read of the
# driver says that no runtime of the script runs. The script is loader.bpf.lua's object installed as
# bare, which has no kernel script, so the pair differs from tests/luaebpf/loader by that script
# alone. The closed driver is the driver itself: a node of the device's numbers, with the mode a
# case gives it, bound over it in a mount namespace of its own, for a CLI without the two
# capabilities that let root past a mode.
#   - with the driver closed, the run pins the maps and the link and puts on the device the program
#     the link holds, and registers no runtime
#   - with the driver closed, the stop exits 0 and takes the link, the maps and the root down, and
#     the program off the device
#   - with the driver closed, a second run redeploys, as a run with no runtime to refuse it does,
#     and a stop of the script once stopped exits 1, not running
#   - with the driver closed, the stop of bare whose object was removed and beside which a kernel
#     script was installed, both under its run, exits 0 and takes the root down all the same: no
#     installed file says whether a runtime runs
#   - the script with a kernel script beside its object writes to the driver: closed, its run exits
#     1, the device refusing the write, and leaves nothing; open, it starts the runtime, and its
#     stop takes the runtime and the root down
#   - with the driver closed and loader and plain, a kernel script with no object, running, a second
#     run of each is refused as already running, which takes no write, and a stop of bare and loader
#     exits 1, the device refusing the write, before it touches either
#   - with the driver closed to reads as well, a run and a stop of bare exit 1, the device refusing
#     the read, with the live root and program untouched
#
# Usage: sudo bash tests/luaebpf/closed.sh

DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"
source "$DIR/common.sh"

# the kernel script of the case's own, which it installs under the run of bare
INSTALLED=$LUAEBPF_SCRIPTS/bare.lua
LUAEBPF_RUNS="bare loader plain"
DEVICE=/dev/lunatik
REFUSAL="lunatik: $DEVICE: Permission denied"
PINNED="counts loader-$LUAEBPF_DEV-link luaebpf_errors luaebpf_errors-lines "
PEERED="counts loader-$LUAEBPF_PEER-link luaebpf_errors luaebpf_errors-lines "
trap 'rm -f "$INSTALLED"; cleanup' EXIT

# barred <mode> <argument>...: the CLI over a node of the driver with that mode
barred() {
	unshare --mount sh -c 'mount -t tmpfs tmpfs "$0" && cp -a "$1" "$0/node" && chmod "$2" "$0/node" &&
		mount --bind "$0/node" "$1" && shift 2 &&
		exec setpriv --bounding-set=-dac_override,-dac_read_search lunatik "$@"' \
		"$LUAEBPF_WORK/barred" "$DEVICE" "$@"
}

closed() { barred 400 "$@"; }

pinned() { ls "$LUAEBPF_ROOT/$1" 2>/dev/null | tr '\n' ' '; }

rm -f "$INSTALLED"
luaebpf_start 7
luaebpf_device || fail "luaebpf: the case could not create $LUAEBPF_DEV"
output=$(luaebpf_stage loader) || { comment "$output"; fail "luaebpf: loader.bpf.lua did not compile"; }
cp "$LUAEBPF_OBJECTS/loader.bpf.o" "$LUAEBPF_OBJECTS/bare.bpf.o" || fail "luaebpf: the case could not install bare"
mkdir "$LUAEBPF_WORK/barred"
output=$(closed -e "return 1" 2>&1)
[ "$output" = "$REFUSAL" ] || { comment "$output"; fail "luaebpf: the case could not close $DEVICE to writes"; }
output=$(closed list 2>&1) || { comment "$output"; fail "luaebpf: the closed driver answers no read"; }

output=$(closed run --dev="$LUAEBPF_DEV" tests/luaebpf/bare 2>&1)
status=$?
pinned=$(pinned bare)
linked=$(bpftool -j link show pinned "$LUAEBPF_ROOT/bare/loader-$LUAEBPF_DEV-link" 2>/dev/null | grep -oP '"prog_id":\K[0-9]+')
attached=$(luaebpf_attached)
listed=$(lunatik list)

[ "$status" -eq 0 ] && [ -z "$output" ] || { comment "$output"; fail "luaebpf: the closed run of bare exited $status"; }
[ "$pinned" = "$PINNED" ] || fail "luaebpf: the root of bare holds '$pinned'"
[ -n "$linked" ] && [ "$linked" = "$attached" ] ||
	fail "luaebpf: $LUAEBPF_DEV carries program '$attached', the pinned link holds '$linked'"
grep -qxF tests/luaebpf/bare <<< "$listed" && fail "luaebpf: a program with no kernel script registered a runtime"
ktap_pass "luaebpf: a program with no kernel script runs with the driver closed to writes"

output=$(closed stop tests/luaebpf/bare 2>&1)
status=$?
left=$(luaebpf_residue bare)

[ "$status" -eq 0 ] && [ -z "$output" ] || { comment "$output"; fail "luaebpf: the closed stop of bare exited $status"; }
[ -z "$left" ] || fail "luaebpf: the closed stop of bare left$left"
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

output=$(closed run --dev="$LUAEBPF_DEV" tests/luaebpf/bare 2>&1)
[ -z "$output" ] || { comment "$output"; fail "luaebpf: the run the changed files are measured against failed"; }
rm -f "$LUAEBPF_OBJECTS/bare.bpf.o" && : > "$INSTALLED" || fail "luaebpf: the case could not change the files of bare"
output=$(closed stop tests/luaebpf/bare 2>&1)
status=$?
left=$(luaebpf_residue bare)
rm -f "$INSTALLED"

[ "$status" -eq 0 ] && [ -z "$output" ] ||
	{ comment "$output"; fail "luaebpf: the closed stop of bare, its files changed, exited $status"; }
[ -z "$left" ] || fail "luaebpf: the closed stop of bare, its files changed, left$left"
ktap_pass "luaebpf: a program alone whose files changed under its run stops with the driver closed"

output=$(closed run --dev="$LUAEBPF_DEV" tests/luaebpf/loader 2>&1)
status=$?
left=$(luaebpf_residue loader)
started=$(lunatik run --dev="$LUAEBPF_DEV" tests/luaebpf/loader 2>&1)
listed=$(lunatik list)
stopped=$(lunatik stop tests/luaebpf/loader 2>&1)
halted=$?
residue=$(luaebpf_residue loader)

[ "$status" -eq 1 ] && [ "$output" = "$REFUSAL" ] ||
	{ comment "$output"; fail "luaebpf: the closed run of loader exited $status"; }
[ -z "$left" ] || fail "luaebpf: the closed run of loader left$left"
[ -z "$started" ] && grep -qxF tests/luaebpf/loader <<< "$listed" ||
	{ comment "$started"; fail "luaebpf: the open run of loader registered no runtime"; }
[ "$halted" -eq 0 ] && [ -z "$residue" ] ||
	{ comment "$stopped"; fail "luaebpf: the stop of loader exited $halted, leaving$residue"; }
ktap_pass "luaebpf: a program with a kernel script runs and stops through the driver"

cp "$LUAEBPF_OBJECTS/loader.bpf.o" "$LUAEBPF_OBJECTS/bare.bpf.o" ||
	fail "luaebpf: the case could not install bare again"
output=$(lunatik run --dev="$LUAEBPF_PEER" tests/luaebpf/bare 2>&1
	lunatik run --dev="$LUAEBPF_DEV" tests/luaebpf/loader 2>&1
	lunatik run tests/luaebpf/plain 2>&1)
first="$(luaebpf_attached) $(luaebpf_attached "$LUAEBPF_PEER")"
again=$(closed run --dev="$LUAEBPF_DEV" tests/luaebpf/loader 2>&1)
ran=$?
plain=$(closed run tests/luaebpf/plain 2>&1)
refused=$?
stopped=$(closed stop tests/luaebpf/bare tests/luaebpf/loader 2>&1)
halted=$?
roots="$(pinned bare)$(pinned loader)"
second="$(luaebpf_attached) $(luaebpf_attached "$LUAEBPF_PEER")"
listed=$(lunatik list)
lunatik stop tests/luaebpf/bare tests/luaebpf/loader tests/luaebpf/plain > /dev/null 2>&1

[ -z "$output" ] || { comment "$output"; fail "luaebpf: the runs the refused stop is measured against failed"; }
[ "$ran" -eq 1 ] && [ "$again" = "lunatik: tests/luaebpf/loader is already running" ] ||
	{ comment "$again"; fail "luaebpf: a second closed run of loader exited $ran"; }
[ "$refused" -eq 1 ] && [ "$plain" = "lunatik: tests/luaebpf/plain is already running" ] ||
	{ comment "$plain"; fail "luaebpf: a second closed run of plain, which has no object, exited $refused"; }
[ "$halted" -eq 1 ] && [ "$stopped" = "$REFUSAL" ] ||
	{ comment "$stopped"; fail "luaebpf: the closed stop of bare and loader exited $halted"; }
[ "$roots" = "$PEERED$PINNED" ] && [ "$second" = "$first" ] && grep -qxF tests/luaebpf/loader <<< "$listed" ||
	fail "luaebpf: the refused stop left '$roots' and programs '$second' where the runs attached '$first'"
ktap_pass "luaebpf: with the driver closed, a stop with a runtime to halt fails before it touches any script"

output=$(lunatik run --dev="$LUAEBPF_DEV" tests/luaebpf/bare 2>&1)
first=$(luaebpf_attached)
again=$(barred 000 run --dev="$LUAEBPF_DEV" tests/luaebpf/bare 2>&1)
ran=$?
stopped=$(barred 000 stop tests/luaebpf/bare 2>&1)
halted=$?
pinned=$(pinned bare)
attached=$(luaebpf_attached)
lunatik stop tests/luaebpf/bare > /dev/null 2>&1

[ -z "$output" ] || { comment "$output"; fail "luaebpf: the run the refused read is measured against failed"; }
[ "$ran" -eq 1 ] && [ "$again" = "$REFUSAL" ] ||
	{ comment "$again"; fail "luaebpf: a run of bare with the driver closed to reads exited $ran"; }
[ "$halted" -eq 1 ] && [ "$stopped" = "$REFUSAL" ] ||
	{ comment "$stopped"; fail "luaebpf: a stop of bare with the driver closed to reads exited $halted"; }
[ "$pinned" = "$PINNED" ] && [ -n "$first" ] && [ "$attached" = "$first" ] ||
	fail "luaebpf: the refused read left '$pinned' and program '$attached' where the run attached '$first'"
ktap_pass "luaebpf: with the driver closed to reads, a run and a stop fail with the live program untouched"

check_dmesg
ktap_totals
[ $KTAP_FAIL -eq 0 ]

