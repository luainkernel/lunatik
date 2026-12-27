#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# A path a thread body looks up resolves from PID 1's root and working
# directory, on every route Lunatik looks a path up by.
#
# From 7.3 a kernel thread's own root is an empty filesystem, where no path is
# found, and Lunatik takes PID 1's for each lookup it makes on a kernel thread;
# up to 7.2 every kernel thread shares PID 1's. path.lua is spawned, so its body
# runs on a kernel thread, and asserts each route there as a case of its own,
# none resting on another: io.open writes a file and reads it back, require
# loads a module its runtime never loaded, lunatik.runtime loads a script,
# data.load reads a file the test wrote, fsnotify marks it, bpf opens a map
# bpftool pinned, an AF_UNIX datagram socket binds to a path, and two others
# reach a socket the script body bound, one sending to its path and one
# connecting to it, and it receives each datagram. A route that looks up from the
# thread's own root fails its case only from 7.3 on: before 7.3 that root is PID
# 1's, and every case passes whether or not Lunatik overrides it. The map case
# skips without bpftool.
#
# The body also loads a script beside a .p7s file that is no signature. Lunatik
# has the kernel verify that file only once it is open, so what
# verify_pkcs7_signature answers the thread, EBADMSG, read from a kprobe, says
# the thread found it. The case skips where tracefs places no probe.
#
# A task that is not a kernel thread keeps its own root and working directory:
# lunatik spawn runs from the scratch directory, and the script body, which runs
# in that task, opens the file the test wrote by a path relative to that
# directory. A build that took PID 1's root and working directory for every task
# would look the file up from PID 1's working directory, from 7.3 on.
#
# Usage: sudo bash tests/thread/path.sh

SCRIPT="tests/thread/path"
SCRATCH="/tmp/lunatik-thread-path"
MARKER="lunatik thread path"
BPF_FS=/sys/fs/bpf
MAP="$BPF_FS/lunatik_thread_path"
PROBES="lunatik_thread_path"
EBADMSG=74

source "$(dirname "$(readlink -f "$0")")/../lib.sh"
source "$(dirname "$(readlink -f "$0")")/driver.sh"

TRACE="$TRACING/instances/$PROBES/trace"

cleanup()
{
	lunatik stop "$SCRIPT" > /dev/null 2>&1
	rm -rf "$SCRATCH"
	rm -f "$MAP"
	kprobe_remove "$PROBES/verified"
}
trap cleanup EXIT
cleanup

mkdir -p -m 0700 "$SCRATCH"
printf '%s' "$MARKER" > "$SCRATCH/file"
echo "return true" > "$SCRATCH/signed.lua"
echo "no signature" > "$SCRATCH/signed.lua.p7s"
mountpoint -q "$BPF_FS" || mount -t bpf bpf "$BPF_FS" 2>/dev/null
bpftool map create "$MAP" type hash key 4 value 4 entries 1 name thread_path > /dev/null 2>&1
kprobe_place "$PROBES/verified" 'verify_pkcs7_signature ret=$retval:s32 comm=$comm' r || kprobe_remove "$PROBES/verified"

ktap_header
ktap_plan 12

mark_dmesg
output=$(cd "$SCRATCH" && lunatik spawn "$SCRIPT" 2>&1)
[ -z "$output" ] || fail "$output"
awaited passed "path connect"
lunatik stop "$SCRIPT" > /dev/null 2>&1

verdict "path body" "a script body opens a file by a path relative to its task's directory"
verdict "path io" "a thread body writes a file by its path and reads it back"
verdict "path require" "a thread body requires a module its runtime never loaded"
verdict "path runtime" "a thread body loads a runtime's script"
name="a thread body finds the signature beside a script it loads"
if [ ! -e "$TRACE" ]; then
	ktap_skip "$name: needs kprobe events"
elif grep -qF "ret=-$EBADMSG comm=\"thread/path\"" "$TRACE"; then
	ktap_pass "$name"
else
	ktap_fail "$name"
fi
verdict "path data" "a thread body reads a file by its path with data.load"
verdict "path mark" "a thread body marks a file by its path"
if [ -e "$MAP" ]; then
	verdict "path map" "a thread body opens a pinned map by its path"
else
	ktap_skip "a thread body opens a pinned map by its path: bpftool cannot pin a map"
fi
verdict "path bind" "a thread body binds an AF_UNIX socket to a path"
verdict "path send" "a thread body sends to an AF_UNIX socket by its path"
verdict "path connect" "a thread body connects to an AF_UNIX socket by its path"

check_dmesg && ktap_pass "no Lua errors in kernel"

ktap_totals

