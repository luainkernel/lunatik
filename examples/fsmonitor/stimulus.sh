#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by tools/examples-run.sh: creates, writes and deletes a file of the watched directory.

WATCHED=/tmp/lunatik-fsmonitor

mkdir $WATCHED
cleanup() { rm -r $WATCHED; }
load examples/fsmonitor/monitor

touch $WATCHED/file
chmod u+x $WATCHED/file # the touch of uutils coreutils sets no attribute of a file it creates
echo data > $WATCHED/file
rm $WATCHED/file
for change in created attributes modified deleted; do
	klog | grep -q "fsmonitor: $change file ino [0-9]* pid [0-9]*" || fail "it logged no '$change file'"
done

echo "it logged the file created, its attributes, modified and deleted"

