#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests that a netlink socket carries a struct file from socket.new to its close:
# the kernel reads it with no test where it asks who opened a netlink socket, for
# an event from another namespace, under NETLINK_LISTEN_ALL_NSID, for an
# rtnetlink request that names another namespace and for a sock_diag reply among
# them. The script closes a socket bound to a port id and binds the next one to
# it, which raises EADDRINUSE where the release is left for later. Then it keeps
# SOCKETS sockets open, which raises the kernel's count of open files by as many,
# and its stop brings the count back; each reading allows half of them for what
# the rest of the host opens and closes meanwhile, and for the count, approximate
# on v6.15 and older.
#
# None of those reads is exercised: on a build whose sockets carry no file,
# reaching one is an oops.
#
# Usage: sudo bash tests/netlink/file.sh

SCRIPT="tests/netlink/file"
MODULE="luasocket"
SOCKETS=1024 # as file.lua opens
REBIND="a closed netlink socket frees its port id at once" # as file.lua names it

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" 2> /dev/null
}
trap cleanup EXIT
cleanup

openfiles() { cut -f 1 /proc/sys/fs/file-nr; }

ktap_header
ktap_plan 4

cat /sys/module/$MODULE/refcnt > /dev/null 2>&1 || skip_script "$MODULE not loaded"

BEFORE=$(openfiles)
run_test "$SCRIPT"
HELD=$(openfiles)
lunatik stop "$SCRIPT" 2> /dev/null
LEFT=$(openfiles)

verdict() { # verdict <case> <command...>: the case passes where the command does
	local name=$1
	shift
	if "$@"; then ktap_pass "$name"; else ktap_fail "$name"; fi
}

verdict "$REBIND" passed "$REBIND"
comment "open files: $BEFORE before, $HELD with $SOCKETS sockets, $LEFT after the stop"
verdict "a netlink socket carries a file" [ $((HELD - BEFORE)) -ge $((SOCKETS / 2)) ]
verdict "a netlink socket's file goes with the socket" [ $((HELD - LEFT)) -ge $((SOCKETS / 2)) ]
check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

