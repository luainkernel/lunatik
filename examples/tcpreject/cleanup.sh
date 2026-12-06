#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#

set -ux

lunatik stop examples/tcpreject/nf_tcpreject # a reload, or a script never run, leaves nothing to stop
nft delete table ip tcpreject
nft delete table ip6 tcpreject
ip link del veth-tcpreject
ip netns del tcpreject
sysctl -e -p /run/tcpreject.sysctl && # skips a device gone since setup, veth-tcpreject among them
	rm /run/tcpreject.sysctl # kept when the restore fails, with the values setup found

