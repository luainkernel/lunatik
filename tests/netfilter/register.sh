#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests what netfilter.register refuses in the table it is given, before any
# hook is registered, each with an error naming the field and the type it got:
# a hook that is missing, as a misspelled one is, or holds a string, a mark or
# a mask that holds a string, a numeric one included, or a boolean, and a pf,
# hooknum or priority that is missing or holds a string. Each of the five numbers
# is refused past its type as well, out of bounds: pf below 0 or past 8 bits,
# hooknum, mark and mask below 0 or past 32, priority past an int, each by a
# value whose low bits a truncating build would register as a hook of its own;
# a mark with a bit outside its mask, which no packet could match, is refused
# naming the mark; a family netfilter keeps no hook table for, UNSPEC or NETDEV,
# is refused naming pf, and a hook past its family's table, INGRESS of INET,
# NUMHOOKS of IPV4, IPV6 and ARP and BROUTING of BRIDGE, naming hooknum, where
# nf_hook_entry_head (net/netfilter/core.c) would WARN, which run_test reads
# from dmesg; on a kernel built without CONFIG_NETFILTER_FAMILY_ARP or
# CONFIG_NETFILTER_FAMILY_BRIDGE that family has no table, and its hook is
# refused naming pf, and where the kernel's configuration cannot be read either
# field is taken for the two; a mark at the top of its range, a mask at either
# end of its range and a priority at either end of an int are accepted.
# The script asks for a LOCAL_OUT hook with each of those from a softirq
# runtime, the context the binding serves; verdict.sh covers the marks that are
# numbers.
#
# Usage: sudo bash tests/netfilter/register.sh

SCRIPT="tests/netfilter/register"
MODULE="luanetfilter"
FIELDSMOD="/lib/modules/lua/tests/netfilter/register_fields.lua"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" 2>/dev/null
	rm -f "$FIELDSMOD"
}
trap cleanup EXIT
cleanup

[ -e /sys/module/$MODULE ] || skip_script "netfilter/register: $MODULE not loaded"

# a family whose table the configuration leaves out is refused at pf, before its hooknum
refused() {
	# with no configuration to read the table may be there or not: a Lua pattern that takes either field
	[ -r /proc/config.gz ] || [ -r "/boot/config-$(uname -r)" ] || { echo "%a+"; return; }
	lacks "CONFIG_NETFILTER_FAMILY_$1" && echo pf || echo hooknum
}
echo "return {ARP = '$(refused ARP)', BRIDGE = '$(refused BRIDGE)'}" > "$FIELDSMOD"

ktap_header
ktap_plan 2

run_test --context=softirq "$SCRIPT" || fail "netfilter.register accepted a field it should refuse, or raised something else"
ktap_pass "a hook that is missing or not a function, a mark or a mask that is not a number, a required field missing or not a number, a field past its range and a mark outside its mask are refused, naming the field"

lunatik stop "$SCRIPT" > /dev/null
check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

