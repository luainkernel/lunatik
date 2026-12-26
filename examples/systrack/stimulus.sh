#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by tools/examples-run.sh: reads the counters, which the reader's own calls move.

load examples/systrack/device

counts=$(cat /dev/systrack)
for call in close openat read write; do
	grep -q "^$call: [1-9]" <<< "$counts" || fail "/dev/systrack counted no $call"
done

echo "/dev/systrack counted close, openat, read and write among $(wc -l <<< "$counts") system calls"

