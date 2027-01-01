#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# A netdevice callback's return reaches the chain only when it is a
# linux.notify code that does not end it: any other value counts as notify.DONE
# and is logged as "invalid notify code". code.lua answers the REGISTER of six dummy devices:
# 5000 for the first, which notifier_to_errno turns into an errno past
# MAX_ERRNO when the chain ends on it, which register_netdevice returns and an
# ERR_PTR caller takes for a pointer; notify.BAD spelled as a string for the
# second, which lua_tointeger reads as the code; one past notify.BAD and -1 for
# the third and fourth, just outside the codes on either side; and notify.BAD
# and notify.STOP for the fifth and sixth. Each one registers, logs the refusal
# and reaches the block code.lua registers after the one that answers. A build
# that hands the codes to the chain has the fifth vetoed and hides the sixth
# from that block. Only the REGISTER of a dummy device is answered with a code
# that ends the chain: on such a build, other events would hang or panic the host.
#
# Usage: sudo bash tests/notifier/code.sh

SCRIPT="tests/notifier/code"
WIDE="codewide0"
STRING="codestr0"
PAST="codepast0"
NEGATIVE="codeneg0"
BAD="codebad0"
STOP="codestop0"
INVALID="luanotifier: invalid notify code"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup()
{
	lunatik stop "$SCRIPT" > /dev/null 2>&1
	for dev in "$WIDE" "$STRING" "$PAST" "$NEGATIVE" "$BAD" "$STOP"; do ip link del "$dev" 2> /dev/null; done
}

trap cleanup EXIT
cleanup

ktap_header
ktap_plan 7

mark_dmesg
run_script --context=softirq "$SCRIPT"

# refused <dev> <description> <n>: the device registers, the block after sees it and <n> refusals are logged
refused()
{
	ip link add "$1" type dummy 2> /dev/null || fail "$2: the registration was vetoed"
	dmesg_since | grep -qF "notifier code: after $1" || fail "$2: the block after missed the event"
	[ "$(dmesg_since | grep -cF "$INVALID")" -ge "$3" ] || fail "$2: the refusal was not logged"
	ktap_pass "$2"
}

refused "$WIDE" "a number past the notify codes counts as DONE and is logged" 1
refused "$STRING" "a notify code spelled as a string counts as DONE and is logged" 2
refused "$PAST" "one past notify.BAD counts as DONE and is logged" 3
refused "$NEGATIVE" "a negative number counts as DONE and is logged" 4
refused "$BAD" "notify.BAD counts as DONE and is logged" 5
refused "$STOP" "notify.STOP counts as DONE and is logged" 6

lunatik stop "$SCRIPT"
check_dmesg && ktap_pass "no Lua errors in kernel"

ktap_totals

