#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Shared setup for the socket tests of a protocol whose module the host may not have loaded (see sctp.sh
# and smc.sh). Source it after lib.sh.
#
# protocol_up loads the module where it is not loaded, and skips the script where the kernel's
# configuration lacks its option or the kernel then registers no protocol of that name.
# protocol_down unloads the module protocol_up loaded, and only that one, and runs in the trap; it waits,
# since the kernel frees a closed SCTP socket, which holds the module, after an RCU grace period.

PROTOCOL_LOADED=

protocol_isloaded() { [ -e "/sys/module/$1/initstate" ]; } # a built-in module has no initstate

protocol_up() { # protocol_up <module> <option> <protocol, as /proc/net/protocols names it>
	lacks "$2" && skip_script "$1: needs $2"
	protocol_isloaded "$1" || { modprobe "$1" 2> /dev/null && protocol_isloaded "$1" && PROTOCOL_LOADED=$1; }
	grep -q "^$3 " /proc/net/protocols || skip_script "$1: this kernel registers no $3 protocol"
}

protocol_down() {
	# rmmod: modprobe -r also unloads the modules it depends on that nothing uses, whoever loaded them
	[ -z "$PROTOCOL_LOADED" ] || awaited rmmod "$PROTOCOL_LOADED" 2> /dev/null
}

