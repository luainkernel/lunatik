#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# What io answers for the failures no file system of the test host gives, from devices this test
# brings: io_fault.c, built against the running kernel's build tree and loaded for the script.
# - read: the device's first read fails with EIO and the next ones end the file, and
#   file:read("a", "a"), whose second format meets that end, still answers EIO; the read after it
#   answers the end;
# - write: the device takes one byte a write, and only the one its offset calls for, so file:write
#   succeeds where it goes on from the byte the last write stopped at, and file:seek answers the
#   bytes written though the device's noop_llseek reads no offset; once the device takes
#   nothing and gives no errno, file:write answers "(no extra info)", 0 and no byte written;
# - seek: file:seek(), which asks for the position alone, answers 0 on a device that seeks and whose
#   reads move no position, and keeps what was read ahead, a pushed-back character included, for the
#   next read, which the device could not give again;
# - close: the device fails its flush with EDQUOT, which file:close answers, the file closed;
# - positionless and unseekable: file:write keeps what was read ahead for the next read, where the
#   file could not give it again: on a device that seeks and whose reads move no position, as a CUSE
#   one, and on one that does not seek and whose reads move it, as a tap one.
# Skips where the running kernel has no build tree.
#
# Usage: sudo bash tests/io/fault.sh

SCRIPT="tests/io/fault"
MODULE="io_fault"
CASES=(read write seek close positionless unseekable)
DIR="$(dirname "$(readlink -f "$0")")"
TMP=""

source "$DIR/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" > /dev/null 2>&1
	grep -q "^$MODULE " /proc/modules && rmmod "$MODULE"
	[ -z "$TMP" ] || rm -rf "$TMP"
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan $((${#CASES[@]} + 1))

[ -f "$BUILD/Makefile" ] || skip_script "io/fault: no build tree at $BUILD"

TMP=$(mktemp -d)
build_module "$DIR/$MODULE.c" "$TMP" || fail "io/fault: $MODULE.c did not build"
insmod "$TMP/$MODULE.ko" || fail "io/fault: $MODULE.ko did not load"

mark_dmesg
run_script "$SCRIPT"
lunatik stop "$SCRIPT" 2>/dev/null

for name in "${CASES[@]}"; do
	passed "$name" && ktap_pass "io/fault: $name" || ktap_fail "io/fault: $name"
done
check_dmesg && ktap_pass "io/fault: no Lua errors, kernel warnings or oopses"

ktap_totals

