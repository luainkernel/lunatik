#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# The call to the personality syscall that a test's handlers act on, and no other. Any process of
# the host may make the same call while a probe is armed, so the scripts' handlers answer only a task
# whose comm is OWN (own.lua). setarch makes it, run through a symlink of that name: the kernel names a
# task after the file it executes, and setarch takes its own name from argv[0]. The argument would not
# tell the call apart: a syscall wrapper receives a pointer to the caller's registers, which a handler
# cannot follow, and the instruction a post handler runs after may have overwritten it.
# This file also defines kprobes, which prints how many kprobes the kernel holds.
# Source this file, and tests/lib.sh, from each case.

OWN="lunatik_own" # must match OWN in own.lua
KPROBES="/sys/kernel/debug/kprobes/list"

# how many kprobes the kernel holds; nothing where debugfs does not say
kprobes() { [ -r "$KPROBES" ] && grep -c "" "$KPROBES"; }

foreign_call() { setarch "$(uname -m)" -R true > /dev/null 2>&1; }

# one call of the case's own, between two of another task, which no count may include; own_call <cpu>
# makes the three on that CPU
own_call()
{
	local dir
	dir=$(mktemp -d)
	ln -s "$(command -v setarch)" "$dir/$OWN"
	(
		[ -z "$1" ] || taskset -cp "$1" "$BASHPID" > /dev/null 2>&1 || exit
		foreign_call
		(exec -a setarch "$dir/$OWN" "$(uname -m)" -R true) > /dev/null 2>&1
		foreign_call
	)
	rm -rf "$dir"
}

