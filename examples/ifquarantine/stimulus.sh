#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by tools/examples-run.sh: pings over a new veth pair, quarantined, allowed and denied.

reaches() { ping -c 1 -W 1 198.51.100.2; }
lists() { sudo cat /dev/ifquarantine | grep -q "^ifq0 [0-9]* $1\$"; }

load examples/ifquarantine/control

sudo ip netns add ifquarantine
cleanup() { sudo ip netns del ifquarantine; } # the veth pair goes with its end there
sudo ip link add ifq0 type veth peer name ifq1 netns ifquarantine
sudo ip addr add 198.51.100.1/24 dev ifq0
sudo ip -n ifquarantine addr add 198.51.100.2/24 dev ifq1
sudo ip link set ifq0 up
sudo ip -n ifquarantine link set ifq1 up

lists DROP || fail "a new interface was not quarantined"
sudo sh -c "echo 'allow=ifq0' > /dev/ifquarantine"
lists ALLOW && awaited reaches || fail "an allowed interface passed no packet"
sudo sh -c "echo 'deny=ifq0' > /dev/ifquarantine"
lists DROP && ! reaches || fail "a denied interface passed packets"

echo "a new veth was quarantined, passed packets once allowed and none once denied"

