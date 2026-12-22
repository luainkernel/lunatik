#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Each open of /dev/lunatik is a session: a chunk or a command written on it is
# answered on it, with the status before the values, and the answer is read whole.
# An open that wrote nothing reads the scripts that run.
#
# The cases write to the device through descriptors of their own, as the CLI
# does, and force the order a race would take rather than wait for one:
#
# - two sessions whose requests interleave, each written before either is read,
#   each read their own reply;
# - a reply longer than one read of cat arrives whole;
# - a session that wrote nothing, on an open for reading alone, reads true and
#   the running scripts, one a line as a chunk that returns the runner's list
#   replies them, however short its reads, and then nothing, which is all that
#   one that wrote reads past its reply;
# - a chunk that returns replies true and its values, tab-separated; one that
#   raises, and one that does not load, reply false and the message;
# - a command, whose words each follow a NUL, replies as a chunk does: startup
#   nothing, and it leaves the runner in the globals of the chunks after it,
#   version the loaded version, and a name no command has false and the message;
# - a word of a command is data: a run and a stop of a name that spells Lua name
#   it whole and run none of it;
# - a chunk with a NUL past its first byte is a chunk.
#
# Usage: sudo bash tests/control/session.sh

SCRIPT="tests/control/idle"
DEVICE="/dev/lunatik"
LONG=200000
TAB=$'\t'
SPELLED='x") error("boom", 0) --'

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	exec 3<&- 4<&- 5<&-
	lunatik stop "$SCRIPT" 2>/dev/null
}
trap cleanup EXIT
cleanup

[ -c "$DEVICE" ] || skip_script "$DEVICE not loaded"

ktap_header
ktap_plan 8

mark_dmesg
run_script "$SCRIPT"
exec 3<> "$DEVICE" 4<> "$DEVICE" 5< "$DEVICE"

printf 'return "one"' >&3
printf 'return "two"' >&4
second=$(cat <&4)
first=$(cat <&3)
[ "$first" = "true${TAB}one" ] && [ "$second" = "true${TAB}two" ] ||
	fail "two interleaved sessions read '$first' and '$second', not their own replies"
ktap_pass "two sessions whose requests interleave each read their own reply"

printf 'return string.rep("x", %d)' "$LONG" >&3
reply=$(cat <&3)
[ "${#reply}" -eq $((LONG + 5)) ] || fail "a reply of $((LONG + 5)) bytes arrived as ${#reply}"
ktap_pass "a reply longer than one read arrives whole"

printf 'return table.concat(lunatik.runner.list(), "\\n")' >&3
listed=$(cat <&3)
rest=$(dd bs=4096 count=1 status=none <&3)
read=$(dd bs=3 status=none <&5)
drained=$(dd bs=4096 count=1 status=none <&5)
[[ "$listed" == "true${TAB}"* ]] && grep -qxF "$SCRIPT" <<< "${listed#*"$TAB"}" ||
	fail "a chunk returning the runner's list replied '$listed'"
[ "$read" = "$listed" ] || fail "a session that wrote nothing read '$read', not '$listed'"
[ -z "$rest" ] && [ -z "$drained" ] || fail "the read after a whole reply read '$rest' and '$drained'"
ktap_pass "a session that wrote nothing reads true and the running scripts, and then nothing"

printf 'return 1, "a"' >&3
values=$(cat <&3)
printf 'error("boom", 0)' >&3
raised=$(cat <&3)
printf 'return (' >&3
unloaded=$(cat <&3)
[ "$values" = "true${TAB}1${TAB}a" ] || fail "a chunk returning 1 and 'a' replied '$values'"
[ "$raised" = "false${TAB}boom" ] || fail "a chunk raising 'boom' replied '$raised'"
[[ "$unloaded" == "false${TAB}"* ]] || fail "a chunk that does not load replied '$unloaded'"
ktap_pass "a reply carries the status before the values: true and the values, or false and the message"

printf '\0startup' >&3
started=$(cat <&3)
printf 'return type(lunatik.runner.list)' >&3
runner=$(cat <&3)
printf 'return _LUNATIK_VERSION' >&3
loaded=$(cat <&3)
printf '\0version' >&3
version=$(cat <&3)
printf '\0missing' >&3
unknown=$(cat <&3)
[ "$started" = "true${TAB}" ] && [ "$runner" = "true${TAB}function" ] ||
	fail "startup replied '$started' and left a runner whose list is '$runner'"
[ "$version" = "$loaded" ] || fail "version replied '$version', not '$loaded'"
[ "$unknown" = "false${TAB}unknown command missing" ] || fail "a name no command has replied '$unknown'"
ktap_pass "a command replies as a chunk does, and startup leaves the runner to the chunks after it"

printf '\0run\0%s' "$SPELLED" >&3
run=$(cat <&3)
printf '\0stop\0%s' "$SPELLED" >&3
stopped=$(cat <&3)
[ "$run" = "false${TAB}cannot open /lib/modules/lua/$SPELLED.lua: ENOENT" ] && [ "$stopped" = "true${TAB}false" ] ||
	fail "a run and a stop of a name that spells Lua replied '$run' and '$stopped'"
ktap_pass "a command's word that spells Lua is the name it was sent as, and none of it runs"

printf 'return #"a\0b"' >&3
length=$(cat <&3)
[ "$length" = "true${TAB}3" ] || fail "a chunk with a NUL past its first byte replied '$length'"
ktap_pass "a chunk with a NUL past its first byte runs as a chunk"

cleanup
check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

