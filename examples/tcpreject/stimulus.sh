#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by tools/examples-run.sh: connects from the namespace to each of the two rejected addresses.

# turning IPv6 forwarding on drops the default routes the kernel learned from router advertisements with accept_ra 1
for uplink in $(ip -6 route show default proto ra | sed -n 's/.* dev \([^ ]*\).*/\1/p'); do
	[ "$(sysctl -n net.ipv6.conf.all.forwarding)" = 1 ] || [ "$(< "/proc/sys/net/ipv6/conf/$uplink/accept_ra")" != 1 ] ||
		fail "its setup.sh would drop the IPv6 default route of $uplink"
done

rejects() {
	sudo ip netns exec tcpreject curl -v --connect-timeout 2 "https://$1" 2>&1 | grep -q "failed: Connection refused"
}

[ ! -e /run/netns/tcpreject ] || fail "/run/netns/tcpreject already exists" # cleanup.sh deletes it by name
cleanup() { sudo examples/tcpreject/cleanup.sh; }
sudo examples/tcpreject/setup.sh
load examples/tcpreject/nf_tcpreject --context=softirq

rejects 8.8.8.8 || fail "a connection to 8.8.8.8 was not reset"
rejects "[2001:4860:4860::8888]" || fail "a connection to 2001:4860:4860::8888 was not reset"

echo "connections to 8.8.8.8 and to 2001:4860:4860::8888 were reset"

