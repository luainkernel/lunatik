#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by tools/examples-run.sh: takes the watched link down and up.

rerouted() { ip route show table 200 | grep -q "^192.0.2.1 dev lo "; }
restored() { ! rerouted; }

sudo ip link add dummy0 type dummy
cleanup() {
	sudo ip link del dummy0
	sudo ip route del 192.0.2.1 dev lo table 200 # left where the reactor stops with the link down
}
sudo ip link set dummy0 up
load examples/netfailover/control --context=softirq
load examples/netfailover/reactor spawn

sudo ip link set dummy0 down
awaited rerouted || fail "dummy0 went down and table 200 got no backup route"
sudo ip link set dummy0 up
awaited restored || fail "dummy0 came up and table 200 kept the backup route"

echo "the backup route entered table 200 with dummy0 down and left it with dummy0 up"

