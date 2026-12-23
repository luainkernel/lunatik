#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Tests what a TCP socket answers when a send timeout (SO_SNDTIMEO) ends its wait
# for a handshake that does not complete. The script connects over the loopback
# of a network namespace of the test's own, where an nft rule drops every segment
# to the port, so the SYN never draws an answer. A connect bounded by the timeout
# answers nil and "EINPROGRESS" once the timeout ends its wait, as a nonblocking
# one does at once (connect.sh). Called again while the handshake still runs, it
# answers nil and "EALREADY", once the timeout ends its wait and at once under
# O_NONBLOCK. A send on the same socket, which waits for the handshake before it
# queues anything, answers false once the timeout ends that wait. The script is
# spawned, and its body calls the connect again under a timeout past the stop, which
# ends the wait for the handshake with a raise of EINTR. A kernel that refuses a
# task's namespace with EOPNOTSUPP skips every case. The shell has to run in the
# initial pid namespace, the only one where the pid socket.new resolves is the one
# the test hands it, and the test skips elsewhere.
#
# Usage: sudo bash tests/socket/inprogress.sh

SCRIPT="tests/socket/inprogress"
MODULE="luasocket"
NETNS="lunatik_inprogress"
PORT=6924

source "$(dirname "$(readlink -f "$0")")/../lib.sh"
source "$(dirname "$(readlink -f "$0")")/../netns.sh"

cleanup() {
	lunatik stop "$SCRIPT" 2> /dev/null
	netns_down
}
trap cleanup EXIT
cleanup

expect() { # expect <line> <description>
	dmesg_since | grep -q "socket inprogress: $1" || fail "$2"
	ktap_pass "$2"
}

ktap_header
ktap_plan 5

cat /sys/module/$MODULE/refcnt > /dev/null 2>&1 || skip_script "$MODULE not loaded"
command -v nsenter > /dev/null 2>&1 || skip_script "inprogress: nsenter not available"
initpidns || skip_script "inprogress: suite runs in a pid namespace of its own"
command -v nft > /dev/null 2>&1 || skip_script "inprogress: nft not available"
netns_up || skip_script "inprogress: cannot create a network namespace"
ip -n "$NETNS" link set lo up 2> /dev/null || skip_script "inprogress: cannot bring loopback up in the namespace"
ip netns exec "$NETNS" nft -f - 2> /dev/null <<EOF || skip_script "inprogress: cannot drop packets in the namespace"
table ip lunatik {
	chain input {
		type filter hook input priority filter; policy accept;
		tcp dport $PORT drop
	}
}
EOF
echo "return {holder = $NSPID}" > "$PIDMOD"

mark_dmesg
output=$(lunatik spawn "$SCRIPT" 2>&1)
[ -z "$output" ] || fail "$output"
sleep 1
cleanup
check_dmesg || { ktap_totals; exit 1; }

if dmesg_since | grep -q "socket inprogress: a task's namespace is refused: EOPNOTSUPP"; then
	skip_script "a task's namespace: this kernel refuses it"
fi

expect "a timed connect answers nil and EINPROGRESS" "socket inprogress: a connect a send timeout ends answers nil and EINPROGRESS"
expect "a timed connect called again answers nil and EALREADY" "socket inprogress: a connect called again that a send timeout ends answers nil and EALREADY"
expect "a nonblocking connect called again answers nil and EALREADY" "socket inprogress: a nonblocking connect called again answers nil and EALREADY"
expect "a timed send while connecting answers false" "socket inprogress: a send a send timeout ends before the handshake answers false"
expect "a stopped connect raises EINTR" "socket inprogress: a stop ends the wait of a connect for the handshake, which raises EINTR under a timeout"

ktap_totals

