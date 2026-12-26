#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# The errno a failed file operation answers is that of the runtime that made it. Two runtimes fail
# at the same time, each on a thread of its own and with an errno of its own, 200000 opens of a
# missing file, ENOENT, against opens of the root directory to write, EISDIR, for as long as those
# last, and each open must answer its own: an errno the two shared would hand one the other's, or
# the 0 io.open stores before it opens. Skips on a single CPU, where the two never overlap.
#
# Usage: sudo bash tests/io/owner.sh

SCRIPT="tests/io/owner"
CASES=(missing directory)

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() { lunatik stop "$SCRIPT" > /dev/null 2>&1; }
trap cleanup EXIT
cleanup

ktap_header
ktap_plan $((${#CASES[@]} + 1))

[ "$(nproc)" -gt 1 ] || skip_script "io/owner: needs two CPUs"

mark_dmesg
output=$(lunatik spawn "$SCRIPT" 2>&1)
[ -z "$output" ] || fail "io/owner: $output"
TRIES=300 awaited dmesg_reaches "missing" 1
lunatik stop "$SCRIPT" > /dev/null 2>&1

for name in "${CASES[@]}"; do
	passed "$name" && ktap_pass "io/owner: $name" || ktap_fail "io/owner: $name"
done
check_dmesg && ktap_pass "io/owner: no Lua errors, kernel warnings or oopses"

ktap_totals

