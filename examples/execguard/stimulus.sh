#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by tools/examples-run.sh: runs a program of the allowlist and one out of it, then one of the
# allowlist from a pid the list names and from one it does not.

SCRIPT=examples/execguard/guard
SCOPE=/tmp/lunatik-execguard

sudo mkdir -m 0755 $SCOPE
cleanup() {
	sudo umount $SCOPE
	sudo rmdir $SCOPE
}

sudo mount -t tmpfs -o size=1M,mode=0755 lunatik-execguard $SCOPE
sudo cp /bin/true $SCOPE/true
sudo cp /bin/true $SCOPE/date # the guard reads the name alone, and a coreutils of one binary does not fit
load $SCRIPT
$SCOPE/true || fail "true, in the allowlist, was refused"
! $SCOPE/date || fail "date, not in the allowlist, was run"
klog | grep -q "execguard: denied date to pid [0-9]*: not in the allowlist" ||
	fail "date was refused with no line in the log"
sudo lunatik stop $SCRIPT
sudo umount $SCOPE

sudo mount -t tmpfs -o size=1M,mode=0755 lunatik-execguard $SCOPE
sudo cp /bin/true $SCOPE/true
coproc LISTED { read -r _ && exec $SCOPE/true; }
listed=$LISTED_PID
sudo tee $SCOPE/pids <<< "$listed"
load $SCRIPT
! $SCOPE/true || fail "true was run by a pid the list does not name"
klog | grep -q "execguard: denied true to pid [0-9]*: pid not allowed" ||
	fail "true was refused with no line in the log"
echo >&"${LISTED[1]}"
wait "$listed" || fail "true was refused to the pid the list names"

echo "it ran true and refused date, and with a pid list ran true for the listed pid alone"

