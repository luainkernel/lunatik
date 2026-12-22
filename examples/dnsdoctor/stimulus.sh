#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by tools/examples-run.sh: resolves lunatik.com from ns1's server before the hook and under it,
# with one runtime and with one per CPU.

SCRIPT=examples/dnsdoctor/nf_dnsdoctor

resolves() { host -4 -W 1 -t A lunatik.com 10.1.1.3 | grep -q "has address $1\$"; }

# cleanup.sh removes these by name
for path in /run/netns/ns1 /run/netns/ns2 /sys/class/net/veth2 /sys/class/net/veth4; do
	[ ! -e $path ] || fail "$path already exists"
done

cleanup() {
	sudo ip netns pids ns1 | xargs -r sudo kill
	wait # for setup.sh, which ends with dnsmasq
	examples/dnsdoctor/cleanup.sh
}
examples/dnsdoctor/setup.sh > /dev/null 2>&1 &
awaited resolves 192.168.10.1 || fail "setup.sh brought up no server that answers for lunatik.com"

for percpu in "" --percpu; do
	load $SCRIPT --context=softirq $percpu
	resolves 10.1.2.3 || fail "lunatik.com did not resolve to 10.1.2.3 under the hook${percpu:+, $percpu}"
	sudo lunatik stop $SCRIPT
done

echo "lunatik.com resolved to 192.168.10.1 before the hook and to 10.1.2.3 under it, plain and --percpu"

