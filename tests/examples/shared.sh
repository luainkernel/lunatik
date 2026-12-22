#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Drives the spawned examples/shared/daemon over its own port with a kernel-side
# client: a GET of a key that was never assigned, and a GET of a key a SET
# removed, must each answer with an empty line rather than take the thread body
# down and leave the port bound with nobody in accept(); and a GET of a key that
# was set must answer with the value and nothing else, a rewrite to a shorter
# value included, which only a byte-exact assertion tells from the whole slot.
#
# A request is a line, however the client's sends split or join them: requests
# sent at once are each answered, in order, up to the line with no key that ends
# the session, and so are requests sent in pieces, which the client spaces for
# the daemon to receive each piece alone. A line of 1024 bytes with its newline
# is served, and as many bytes with no newline end the session with no reply. A
# line that does not open with its key, "=key", ends the session too, rather than
# answer the key it carries further on.
#
# The peer that resets its session is a userspace one, shared_reset.c, which the
# test builds with gcc and skips without: luasocket's release shuts the socket
# down before releasing it, so a lunatik client always says goodbye
# with a FIN, which the daemon reads as a clean end of session. A close with the
# reply still unread is what the daemon raises on, and only a later connection
# getting an answer tells that it survived.
#
# Usage: sudo bash tests/examples/shared.sh

SCRIPT="tests/examples/shared_client"
EXAMPLE="examples/shared/daemon"
MODULE="luasocket"
SLEEP=1
BINDS=15
BIND_WAIT=5
DIR="$(dirname "$(readlink -f "$0")")"
RESET_BIN="$(mktemp)"

source "$DIR/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" > /dev/null 2>&1
	lunatik stop "$EXAMPLE" > /dev/null 2>&1
	rm -f "$RESET_BIN"
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 10

cat /sys/module/$MODULE/refcnt > /dev/null 2>&1 || skip_script "$MODULE not loaded"

mark_dmesg
# a run the daemon did not survive leaves its session for the runtime teardown to
# close, and that close sends the first FIN, so 127.0.0.1:90 sits in TIME_WAIT
# until TCP_TIMEWAIT_LEN; no bind gets past it without SO_REUSEADDR
for _ in $(seq 1 $BINDS); do
	spawned=$(lunatik spawn "$EXAMPLE" 2>&1)
	case "$spawned" in *EADDRINUSE*) sleep $BIND_WAIT ;; *) break ;; esac
done
[ -z "$spawned" ] || { comment "$spawned"; fail "$EXAMPLE did not spawn"; }
sleep $SLEEP

run_script "$SCRIPT"
lunatik stop "$SCRIPT" > /dev/null 2>&1

dmesg_since | grep -q "shared example: unset ok" || fail "a GET of a key never assigned did not answer"
ktap_pass "shared: a GET of a key that was never assigned answers with an empty line"

dmesg_since | grep -q "shared example: removed ok" || fail "a GET of a key a SET removed did not answer"
ktap_pass "shared: a GET of a key a SET removed answers with an empty line"

if build_peer "$DIR/shared_reset.c" "$RESET_BIN"; then
	reset=$("$RESET_BIN" 2>&1) || { comment "$reset"; fail "no answer after a peer reset its session"; }
	ktap_pass "shared: a peer that resets its session does not end the daemon"
else
	ktap_skip "shared: a peer that resets its session does not end the daemon"
fi

dmesg_since | grep -q "shared example: value ok" || fail "a GET did not answer with the value alone"
ktap_pass "shared: a GET answers with the value and nothing else"

dmesg_since | grep -q "shared example: rewrite ok" || fail "a rewritten key did not answer with the new value alone"
ktap_pass "shared: a SET over a longer value answers with the shorter one alone"

dmesg_since | grep -q "shared example: together ok" || fail "requests sent at once were not each answered"
ktap_pass "shared: requests sent at once are each answered, up to the line with no key"

dmesg_since | grep -q "shared example: pieces ok" || fail "requests sent in pieces were not each answered"
ktap_pass "shared: requests sent in pieces are each answered"

dmesg_since | grep -q "shared example: longest ok" || fail "a line of 1024 bytes was not served"
ktap_pass "shared: a line of 1024 bytes is served"

dmesg_since | grep -q "shared example: overlong ok" || fail "1024 bytes with no newline did not end the session"
ktap_pass "shared: 1024 bytes with no newline end the session"

dmesg_since | grep -q "shared example: keyless ok" || fail "a line that does not open with its key did not end the session"
ktap_pass "shared: a line that does not open with its key ends the session"

cleanup
check_dmesg || { ktap_totals; exit 1; }

ktap_totals

