#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by tools/examples-run.sh: queries the blacklisted name, with one runtime and with one per CPU.

SCRIPT=examples/dnsblock/nf_dnsblock

blocked() { klog | grep -c "DNS query for example.net blocked" || true; }

for percpu in "" --percpu; do
	before=$(blocked)
	load $SCRIPT --context=softirq $percpu
	! host -4 -W 2 example.net || fail "example.net was resolved under the hook${percpu:+, $percpu}"
	[ "$(blocked)" -gt "$before" ] || fail "no query for example.net reached the hook${percpu:+, $percpu}"
	sudo lunatik stop $SCRIPT
done

echo "a query for example.net got no answer and was logged as blocked, plain and --percpu"

