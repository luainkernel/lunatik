#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# What the kernel answers of a script's signature, <script>.lua.p7s, and what a
# script or a chunk it did not verify does: on a locked-down kernel it is
# refused, runs nothing, reports the refusal to its caller and leaves a line in
# the log; on another it runs. The level is read from
# /sys/kernel/security/lockdown and never written, since only a reboot lowers it.
#
# - a chunk written to /dev/lunatik, by -e and by the REPL, whose write fails
#   with EPERM where refused;
# - a script with no signature, with a file that is no signature, with one by a
#   key the kernel does not hold and with a trusted one of other bytes: ENODATA,
#   EBADMSG, ENOKEY and EKEYREJECTED;
# - the bytes of a signed kernel module, dummy, beside the signature cut from its
#   end: the kernel accepts them with no key enrolled, and they reach the
#   compiler, which refuses them as no Lua;
# - the unsigned script again, by a script's require, loadfile and dofile;
# - a bytecode chunk with no signature;
# - a copy of a script and of its signature, whose bytes then change;
# - a script read from a FIFO, which gives its bytes once: a load that read the
#   file again after verifying it would wait there until the run times out;
# - a script, the module it requires, and the runtime, the thread and the device
#   it starts, which run on either kernel.
#
# Where the kernel is not locked down a run tells nothing of the answer, so it is
# read from the kernel's calls, what verify_pkcs7_signature returned to the CLI's
# task and whether that task asked security_locked_down; those cases skip where
# tracefs places no probe. On a locked-down kernel the refusal names the answer,
# and the suite skips unless its installed scripts are signed.
#
# Usage: sudo bash tests/lockdown/run.sh

SUITE="tests/lockdown"
ROOT="/lib/modules/lua/$SUITE"
STARTS="$SUITE/starts"
LOADS="$SUITE/loads"
WRITTEN="unsigned malformed stranger other module chunk replaced fifo"
RAN="lockdown: ran"
CHUNK="print('$RAN')"
REFUSAL="lunatik: /dev/lunatik: chunk refused under lockdown"
DEVICE="/dev/lunatik_lockdown"
PROBES="lunatik_lockdown"
MARKER="~Module signature appended~"
TIMEOUT=10
TMP=""
WRITER=""

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

TRACE="$TRACING/instances/$PROBES/trace"

cleanup() {
	local name
	[ -z "$WRITER" ] || kill "$WRITER" 2>/dev/null
	for name in $WRITTEN; do
		lunatik stop "$SUITE/$name" > /dev/null 2>&1
		rm -f "${ROOT:?}/${name:?}.lua" "${ROOT:?}/${name:?}.lua.p7s"
	done
	lunatik stop "$STARTS" "$LOADS" > /dev/null 2>&1
	kprobe_remove "$PROBES/verified"
	kprobe_remove "$PROBES/asked"
	[ -z "$TMP" ] || rm -rf "${TMP:?}"
}
trap cleanup EXIT
cleanup
TMP=$(mktemp -d)

LEVEL=$(grep -o '\[[a-z]*\]' /sys/kernel/security/lockdown 2>/dev/null)
islocked() { [ -n "$LEVEL" ] && [ "$LEVEL" != "[none]" ]; }

ktap_header
ktap_plan 13
if islocked && [ ! -e "$ROOT/ran.lua.p7s" ]; then
	skip_script "lockdown: the installed scripts carry no signature"
fi

isprobed() { [ -e "$TRACE" ]; }
kprobe_place "$PROBES/verified" 'verify_pkcs7_signature ret=$retval:s32 comm=$comm' r &&
	kprobe_place "$PROBES/asked" 'security_locked_down what=$arg1:s32 comm=$comm' || kprobe_remove "$PROBES/verified"

ran() { dmesg_since | grep -cF "$RAN"; }

# request <lunatik argument>...: runs the CLI and keeps in $status, $err and $runs how it exited, what it
# said and how many times the mark was left
request() {
	local before
	before=$(ran)
	isprobed && : > "$TRACE"
	err=$(timeout "$TIMEOUT" lunatik "$@" 2>&1)
	status=$?
	runs=$(($(ran) - before))
}

# answered <ret> <asked>: prints how the last request's calls differ from one that verify_pkcs7_signature
# returned <ret> to, nothing where it was not called, and that asked of the lockdown <asked> times
answered() {
	local ret asked
	ret=$(grep -oP 'ret=\K-?[0-9]+(?= comm="lunatik")' "$TRACE" | xargs)
	# what=1 is LOCKDOWN_MODULE_SIGNATURE, the question the loader and the driver ask
	asked=$(grep -cF 'what=1 comm="lunatik"' "$TRACE")
	[ "$ret" = "$1" ] || echo "verify_pkcs7_signature returned '$ret', not '$1'"
	[ "$asked" -eq "$2" ] || echo "the lockdown was asked $asked times, not $2"
}

# refused <message> <line>: prints how the last request differs from one refused with the message and the
# line in the log
refused() {
	[ "$status" -eq 1 ] && [ "$err" = "lunatik: $1" ] || echo "not refused (status $status): $err"
	[ "$runs" -eq 0 ] || echo "a refused request ran"
	dmesg_reaches "$2" 1 || echo "no line in the log: $2"
}

served() {
	[ "$status" -eq 0 ] && [ -z "$err" ] || echo "failed (status $status): $err"
	[ "$runs" -eq 1 ] || echo "ran $runs times, not once"
}

verdict() {
	if [ -z "$2" ]; then
		ktap_pass "$1"
	else
		comment "$2"
		ktap_fail "$1"
	fi
}

# unverified <script> <errno name>: runs a script the kernel does not verify and prints what went wrong
unverified() {
	local message="cannot verify $ROOT/$1.lua: $2"
	request run "$SUITE/$1"
	if islocked; then refused "$message" "lunatik: $message"; else served; fi
	lunatik stop "$SUITE/$1" > /dev/null 2>&1
}

# told <case> <why>: the verdict of a case that reads the kernel's answer, which only a refusal or a probe tells
told() {
	if [ -z "$2" ] && ! islocked && ! isprobed; then
		ktap_skip "$1: needs kprobe events"
	else
		verdict "$1" "$2"
	fi
}

# answer <case> <script> <errno name> <ret>: runs a script the kernel does not verify and reads what it answered
answer() {
	told "$1" "$(unverified "$2" "$3"; islocked || ! isprobed || answered "$4" 1)"
}

# writes the bytes of a signed module and its signature to $TMP/module and $TMP/signature: scripts/sign-file
# appends the signature, a struct module_signature of 12 bytes, the last four its length, and the marker
split_module() {
	local path length end
	path=$(modinfo -n dummy 2>/dev/null) || return 1
	case "$path" in
		*.zst) zstd -dcq "$path" ;;
		*.xz) xz -dc "$path" ;;
		*.gz) gzip -dc "$path" ;;
		*) cat "$path" ;;
	esac > "$TMP/signed" 2>/dev/null && tail -c 28 "$TMP/signed" | grep -qaxF "$MARKER" || return 1
	length=$((0x$(tail -c 32 "$TMP/signed" | head -c 4 | od -An -tx1 | tr -d ' ')))
	end=$(($(stat -c %s "$TMP/signed") - 40))
	head -c "$end" "$TMP/signed" | tail -c "$length" > "$TMP/signature"
	head -c $((end - length)) "$TMP/signed" > "$TMP/module"
}

# signs as scripts/sign-file -d does, with a key made here
sign() {
	openssl req -x509 -newkey rsa:2048 -nodes -subj /CN=lunatik -keyout "$TMP/key" -out "$TMP/cert" 2>/dev/null &&
		openssl cms -sign -binary -noattr -nocerts -md sha512 -outform DER -signer "$TMP/cert" \
			-inkey "$TMP/key" -in "$1" -out "$1.p7s" 2>/dev/null
}

# written <lunatik argument>...: has the CLI write one chunk, the one -e names or the line the REPL reads, and
# prints what went wrong
written() {
	request "$@"
	if islocked; then
		refused "Operation not permitted" "$REFUSAL"
	else
		served
		! isprobed || answered "" 1
	fi
}

mark_dmesg

verdict "a chunk written to /dev/lunatik runs only where the kernel is not locked down" \
	"$(written -e "$CHUNK"; written <<< "$CHUNK")"

for name in unsigned malformed stranger other; do cp "$ROOT/ran.lua" "$ROOT/$name.lua"; done
echo "no signature" > "$ROOT/malformed.lua.p7s"

answer "a script with no signature is not verified: ENODATA" unsigned ENODATA ""
answer "a file that is no signature does not verify a script: EBADMSG" malformed EBADMSG -74

name="a signature by a key the kernel does not hold does not verify a script: ENOKEY"
if sign "$ROOT/stranger.lua"; then
	answer "$name" stranger ENOKEY -126
else
	ktap_skip "$name: needs openssl"
fi

other="a trusted signature of other bytes does not verify a script: EKEYREJECTED"
accepted="a trusted signature of a script's bytes verifies it, and the lockdown is not asked"
if split_module; then
	cp "$TMP/signature" "$ROOT/other.lua.p7s"
	answer "$other" other EKEYREJECTED -129

	cp "$TMP/module" "$ROOT/module.lua"
	cp "$TMP/signature" "$ROOT/module.lua.p7s"
	request run "$SUITE/module"
	told "$accepted" "$([[ "$err" == *"unexpected symbol"* ]] || echo "did not reach the compiler: $err"
		islocked || ! isprobed || answered 0 0)"
else
	ktap_skip "$other: needs a signed dummy module"
	ktap_skip "$accepted: needs a signed dummy module"
fi

request run "$LOADS"
why=$(for route in require loadfile dofile; do
	if islocked; then
		dmesg_since | grep -qE "lockdown: $route: .*cannot verify $ROOT/unsigned\.lua: ENODATA" ||
			echo "$route did not return the refusal"
	else
		dmesg_reaches "lockdown: $route: loaded" 1 || echo "$route did not load the script"
	fi
done
islocked && [ "$runs" -ne 0 ] && echo "a refused script ran")
verdict "require, loadfile and dofile load an unsigned script only where the kernel is not locked down" "$why"

name="a chunk lunatic compiled is held to its signature as source is"
if lunatic -s -o "$ROOT/chunk.lua" "$ROOT/ran.lua" 2>/dev/null; then
	verdict "$name" "$(unverified chunk ENODATA)"
else
	ktap_skip "$name: needs lunatic"
fi

cp "$ROOT/ran.lua" "$ROOT/replaced.lua"
[ ! -e "$ROOT/ran.lua.p7s" ] || cp "$ROOT/ran.lua.p7s" "$ROOT/replaced.lua.p7s"
request run "$SUITE/replaced"
lunatik stop "$SUITE/replaced" > /dev/null 2>&1
why=$(served)
echo "-- changed" >> "$ROOT/replaced.lua"
verdict "a script whose bytes change is verified again at its next start" "$why$(unverified replaced EKEYREJECTED)"

mkfifo "$ROOT/fifo.lua"
[ ! -e "$ROOT/ran.lua.p7s" ] || cp "$ROOT/ran.lua.p7s" "$ROOT/fifo.lua.p7s"
cat "$ROOT/ran.lua" > "$ROOT/fifo.lua" &
WRITER=$!
request run "$SUITE/fifo"
verdict "the bytes a load verified are the bytes it runs, read once" "$(served)"

before=$(ran)
err=$(lunatik spawn "$STARTS" 2>&1)
level=$(islocked && echo true || echo false)
why=$([ -z "$err" ] || echo "$err"
	[ $(($(ran) - before)) -eq 1 ] || echo "the module did not run"
	dmesg_reaches "lockdown: locked down: $level" 1 || echo "lunatik.lockeddown() did not answer $level")
verdict "a script and the module it requires run, and lunatik.lockeddown() answers the kernel's level" "$why"

why=$(awaited dmesg_reaches "lockdown: child ran" 1 || echo "the thread did not run"
	[ -c "$DEVICE" ] || echo "no $DEVICE")
verdict "that script starts a runtime, a thread and a device" "$why"
lunatik stop "$STARTS"

check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

