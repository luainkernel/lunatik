#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by tools/examples-run.sh: captures a frame on a veth pair.

sudo ip link add veth0 type veth peer name veth1
cleanup() { sudo ip link del veth0; }
sudo ip link set veth0 up
sudo ip link set veth1 up

load examples/lldpd/daemon spawn
frame=$(sudo timeout 40 tcpdump -i veth0 -c 1 -e ether proto 0x88cc -vv || true) # a frame goes out every 30 s
grep -q lunatik-lldpd <<< "$frame" || fail "tcpdump saw no frame of lunatik-lldpd on veth0"

echo "tcpdump captured its LLDP frame on veth0"

