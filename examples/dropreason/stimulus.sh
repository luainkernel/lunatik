#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by tools/examples-run.sh: sends a datagram to a port nobody listens on and reads the counts.

load examples/dropreason/monitor --context=hardirq
echo x > /dev/udp/127.0.0.1/9999

drops=$(sudo lunatik -e 'return require("examples.dropreason.report").report()')
grep -qE '^ *[1-9][0-9]*  NO_SOCKET$' <<< "$drops" || fail "the report counted no NO_SOCKET drop"

echo "a datagram to a closed port was counted as a NO_SOCKET drop"

