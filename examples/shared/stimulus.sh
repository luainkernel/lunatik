#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by tools/examples-run.sh: assigns a key, retrieves it and retrieves one never assigned.

load examples/shared/daemon spawn

# the daemon reads one request from what a receive returns, so each goes in a segment of its own
requests() {
	local request
	for request in foo=bar foo nokey; do
		echo $request
		sleep 1
	done
}
replies=$(requests | timeout 5 nc 127.0.0.1 90 | tr '\n' '|')
[ "$replies" = "bar||" ] || fail "127.0.0.1:90 answered '$replies' for 'bar||'"

echo "foo=bar was assigned and retrieved, and a key never assigned answered an empty line"

