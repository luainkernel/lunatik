#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# The CLI exits by the status the driver replies with: an operation the kernel
# refuses exits 1 with its message on stderr and nothing on stdout, one it
# serves exits 0.
#
# - a run of a script that does not exist exits 1, its error on stderr;
# - a run of idle.lua exits 0 with nothing on stdout or stderr;
# - a second run of it exits 1, already running, on stderr;
# - list exits 0 and names it, and a stop exits 0 and it is gone from list;
# - the REPL prints a value longer than one read of the CLI whole;
# - a reply without a status, which /dev/null bound over /dev/lunatik in a mount
#   namespace of its own stands for, fails -e, -V, load, unload, run, stop and
#   list with exit 1, couldn't read, and nothing on stdout, and the unload
#   removes no module: a read that answers nothing is not one that lists nothing;
# - a read or a write that fails, as those of /dev/net/tun bound there do with
#   no interface set, fails the same commands with exit 1 and the system's
#   message alone, with no position of the CLI's, and the unload removes no
#   module: a read the system refuses is not one that lists nothing either.
#
# Usage: sudo bash tests/control/status.sh

SCRIPT="tests/control/idle"
MISSING="tests/control/missing"
LONG=10000
DEVICE="/dev/lunatik"
REFUSAL="couldn't read $DEVICE: loaded from another build"
TUN="/dev/net/tun"
EBADFD="File descriptor in bad state"
TUN_LOADED=0

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" 2>/dev/null
	lunatik load 2>/dev/null
	[ -z "$ANOTHER" ] || rm -rf "$ANOTHER"
	[ "$TUN_LOADED" = 1 ] && modprobe -r tun 2>/dev/null
}
trap cleanup EXIT
cleanup

ANOTHER=$(mktemp -d)
cat > "$ANOTHER/lunatik" <<END
#!/bin/sh
exec unshare --mount sh -c 'mount --bind \$STANDIN $DEVICE && exec "\$0" "\$@"' "$(command -v lunatik)" "\$@"
END
chmod 755 "$ANOTHER/lunatik"

# the CLI against $STANDIN bound over the driver: /dev/null, which replies without a status, unless set
another() {
	STANDIN="${STANDIN:-/dev/null}" PATH="$ANOTHER:$PATH" cli "$@"
}

# refused <what> <message>: fails unless each command that reaches the driver exits 1 with the message alone on
# stderr, and the unload among them removes no module
refused() {
	local what="$1" message="$2" loaded args m
	loaded=$(ls /sys/module/lunatik/holders)
	for args in "-e return" "-V" "load" "unload" "run $SCRIPT" "stop $SCRIPT" "list"; do
		another $args
		[ "$status" -eq 1 ] && [ -z "$out" ] && [ "$err" = "lunatik: $message" ] ||
			fail "lunatik $args against $what exited $status with '$out' on stdout and '$err' on stderr"
	done
	for m in $loaded; do
		[ -d "/sys/module/$m" ] || fail "an unload against $what removed $m"
	done
}

ktap_header
ktap_plan 8

mark_dmesg

cli run "$MISSING"
[ "$status" -eq 1 ] && [ -z "$out" ] && [ -n "$err" ] ||
	fail "a run of a missing script exited $status with '$out' on stdout and '$err' on stderr"
ktap_pass "a run of a script that does not exist exits 1 with its error on stderr"

cli run "$SCRIPT"
[ "$status" -eq 0 ] && [ -z "$out" ] && [ -z "$err" ] ||
	fail "a run exited $status with '$out' on stdout and '$err' on stderr"
ktap_pass "a run exits 0 with nothing on stdout or stderr"

cli run "$SCRIPT"
[ "$status" -eq 1 ] && [ -z "$out" ] && [[ "$err" == *"already running"* ]] ||
	fail "a second run exited $status with '$out' on stdout and '$err' on stderr"
ktap_pass "a second run of a running script exits 1, already running, on stderr"

cli list
[ "$status" -eq 0 ] && [[ "$out" == *"$SCRIPT"* ]] || fail "list exited $status with '$out'"
cli stop "$SCRIPT"
[ "$status" -eq 0 ] || fail "a stop exited $status with '$err'"
cli list
[[ "$out" != *"$SCRIPT"* ]] || fail "a stopped script is still listed: '$out'"
ktap_pass "list exits 0 and names a running script, and a stop exits 0 and removes it"

# readline echoes a piped line to stdout, so the chunk spells its x as \120
value=$(printf 'string.rep("\\120", %d)\n' "$LONG" | lunatik | tr -cd x)
[ "${#value}" -eq "$LONG" ] || fail "a value of $LONG bytes reached the REPL as ${#value}"
ktap_pass "the REPL prints a value longer than one read whole"

refused "a reply without a status" "$REFUSAL"
ktap_pass "a reply without a status fails -e, -V, load, unload, run, stop and list, and the unload removes no module"

if [ -c "$TUN" ]; then
	lsmod | grep -q '^tun ' || TUN_LOADED=1
	STANDIN=$TUN refused "a read or a write that fails" "$EBADFD"
	ktap_pass "a read or a write that fails fails the same commands with the system's message alone"
else
	ktap_skip "a read or a write that fails fails the same commands ($TUN: the kernel builds no CONFIG_TUN)"
fi

check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

