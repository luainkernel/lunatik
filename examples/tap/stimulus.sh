#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by tools/examples-run.sh: reads the line of a frame of the loopback.

load examples/tap/device

ping -c 1 127.0.0.1
# a second read, as cat makes, may wait for a frame until timeout signals it, which the device logs as an error
frame=$(timeout 5 head -n 1 /dev/tap || true)
grep -qE $'^[0-9A-F]+\t[0-9A-F]+\t[0-9A-F]+\t[0-9]+$' <<< "$frame" || fail "/dev/tap printed no frame"

echo "/dev/tap printed a frame's addresses, type and size"

