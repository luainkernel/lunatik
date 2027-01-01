#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# The CLI's usage and version: what asks for them prints them on stdout and
# exits 0, and what it cannot read exits 2 with the usage on stderr.
#
# - -h and --help print the usage on stdout, exit 0;
# - an unknown option, an unknown command, a verb without its script, list with
#   one, a word after load, unload, reload or status, a second suite given to
#   test, -e without a chunk, a value given to --help, a chunk or -i given with
#   a command, an option on the wrong side of the verb, -c without a context, a
#   value given to --percpu, a context or percpu given to stop or list, bpf
#   without its program file or with a word after it, bpf --errors without its
#   script or with a word after it, -c given to bpf, -o
#   without an object, -o given to run, --btf without a file, --btf given to
#   run, --scripts without a directory, --scripts given to run, --dev without a
#   device, --dev given to stop, --dev given to run for a script with no
#   compiled program, a device named twice, attach or detach without a script,
#   with a word after it, without --dev or with a context or percpu, --before or
#   --after without a script, a value given to --first, a place given to detach
#   or stop, or to run for a script with no compiled program, two places given to
#   run or attach, and a script an attach places beside itself each exit 2 with a
#   line naming it and the usage on stderr, and nothing on stdout;
# - -V and --version print the loaded version, "Lunatik <major>.<minor>", exit 0,
#   and with the modules unloaded -V exits 1, not loaded; the modules are loaded
#   again after it;
# - each module status reports as loaded carries as its version the release -V
#   prints: modpost writes the srcversion reload compares only for a module that
#   declares a version, unless the kernel sets CONFIG_MODULE_SRCVERSION_ALL;
# - status prints through a modinfo that takes no option, as OpenWrt's does,
#   what it prints through the host's;
# - status through a modinfo that reads every installed module as another build
#   names each loaded module as not the installed build.
#
# Usage: sudo bash tests/cli/usage.sh

USAGE="usage: lunatik"
STALE=" is not the installed build"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	lunatik load 2>/dev/null
	[ -z "$SHIM" ] || rm -rf "$SHIM"
}
trap cleanup EXIT
cleanup

# fails unless the CLI exits 2 with the line named and the usage on stderr, and nothing on stdout
misused() {
	local line="$1"
	shift
	cli "$@"
	[ "$status" -eq 2 ] && [ -z "$out" ] && [[ "$err" == *"lunatik: $line"* ]] && [[ "$err" == *"$USAGE"* ]] ||
		fail "lunatik $* exited $status with '$out' on stdout and '$err' on stderr"
}

ktap_header
ktap_plan 8

mark_dmesg

for flag in -h --help; do
	cli "$flag"
	[ "$status" -eq 0 ] && [[ "$out" == "$USAGE"* ]] && [ -z "$err" ] ||
		fail "lunatik $flag exited $status with '$out' on stdout and '$err' on stderr"
done
ktap_pass "-h and --help print the usage on stdout, exit 0"

misused "unknown option -x" -x
misused "unknown command foo" foo
misused "run takes a script" run
misused "spawn takes a script" spawn
misused "list takes no script" list tests/cli/idle
for verb in load unload reload status; do
	misused "extra operand x" "$verb" x
done
misused "extra operand b" test a b
misused "-e takes a value" -e
misused "--help takes no value" --help=x
misused "-e takes no command" -e "return 1" list
misused "-i takes no command" -i list
misused "unknown option -c" -c softirq run tests/cli/idle
misused "unknown option -e" run -e "return 1" tests/cli/idle
misused "-c takes a value" run -c
misused "--percpu takes no value" run --percpu=x tests/cli/idle
misused "stop takes no context and no percpu" stop -p tests/cli/idle
misused "list takes no context and no percpu" list -c softirq
misused "bpf takes a program file" bpf
misused "bpf takes nothing after the program file" bpf a.bpf.lua b.bpf.lua
misused "bpf --errors takes a script" bpf --errors
misused "bpf --errors takes nothing after the script" bpf --errors tests/cli/idle tests/cli/other
misused "unknown option -c" bpf -c softirq a.bpf.lua
misused "-o takes a value" bpf -o
misused "unknown option -o" run -o x.o tests/cli/idle
misused "--btf takes a value" bpf --btf
misused "unknown option --btf" run --btf=x tests/cli/idle
misused "--scripts takes a value" bpf --scripts
misused "unknown option --scripts" run --scripts=x tests/cli/idle
misused "--dev takes a value" run --dev
misused "unknown option --dev" stop --dev=x tests/cli/idle
misused "tests/cli/idle has no compiled program for --dev" run --dev=x tests/cli/idle
misused "--dev names x twice" run --dev=x --dev=y --dev=x tests/cli/idle
for verb in attach detach; do
	misused "$verb takes a script" "$verb" --dev=x
	misused "$verb takes a script" "$verb" -c softirq --dev=x
	misused "$verb takes nothing after the script" "$verb" --dev=x tests/cli/idle tests/cli/other
	misused "$verb needs --dev" "$verb" tests/cli/idle
	misused "$verb takes no context and no percpu" "$verb" -c softirq --dev=x tests/cli/idle
	misused "$verb takes no context and no percpu" "$verb" -p --dev=x tests/cli/idle
	misused "--dev names x twice" "$verb" --dev=x --dev=x tests/cli/idle
done
misused "--first takes no value" run --first=x tests/cli/idle
misused "--before takes a value" run --before
misused "--after takes a value" run --after
for place in --first --before=tests/cli/other --after=tests/cli/other; do
	misused "tests/cli/idle has no compiled program for ${place%%=*}" run "$place" tests/cli/idle
	misused "unknown option ${place%%=*}" detach "$place" --dev=x tests/cli/idle
	misused "unknown option ${place%%=*}" stop "$place" tests/cli/idle
	for verb in run attach; do
		misused "$verb takes one place: --first, --before or --after" "$verb" --first "$place" tests/cli/idle
	done
done
misused "run takes one place: --first, --before or --after" run --before=a --after=b tests/cli/idle
misused "attach cannot place tests/cli/idle before or after itself" attach --dev=x --after=tests/cli/idle tests/cli/idle
ktap_pass "what the CLI cannot read exits 2 with a line naming it and the usage on stderr"

version=$(lunatik -e "return _LUNATIK_VERSION")
[[ "$version" =~ ^Lunatik\ [0-9]+\.[0-9]+$ ]] || fail "_LUNATIK_VERSION is '$version', not Lunatik <major>.<minor>"
for flag in -V --version; do
	cli "$flag"
	[ "$status" -eq 0 ] && [ "$out" = "$version" ] || fail "lunatik $flag exited $status with '$out', not '$version'"
done
ktap_pass "-V and --version print the loaded version, Lunatik <major>.<minor>, exit 0"

release=${version#Lunatik }
cli status
modules=$(printf '%s\n' "$out" | sed -n 's/ is loaded$//p')
[ -n "$modules" ] || fail "status named no loaded module: '$out'"
for m in $modules; do
	loaded=$(cat "/sys/module/$m/version" 2>/dev/null)
	[ "$loaded" = "$release" ] || fail "$m carries version '$loaded', not '$release'"
done
ktap_pass "each loaded module carries as its version the release -V prints"

cli status
plain=$out
SHIM=$(mktemp -d)
printf '#!/bin/sh\n[ "$#" -eq 1 ] && exec %s "$1"\nexit 1\n' "$(command -v modinfo)" > "$SHIM/modinfo"
chmod +x "$SHIM/modinfo"
PATH="$SHIM:$PATH" cli status
[ "$out" = "$plain" ] || fail "status through a modinfo that takes no option printed '$out', not '$plain'"
ktap_pass "status prints the same through a modinfo that takes no option"

printf '#!/bin/sh\n%s "$@" | sed "s/^srcversion:.*/srcversion: 0/"\n' "$(command -v modinfo)" > "$SHIM/modinfo"
PATH="$SHIM:$PATH" cli status
for m in $modules; do
	printf '%s\n' "$out" | grep -qxF "$m$STALE" || fail "status over another build did not name $m: '$out'"
done
ktap_pass "status names each module modinfo reads as another build"

lunatik unload || fail "the modules did not unload"
cli -V
[ "$status" -eq 1 ] && [ -z "$out" ] && [ "$err" = "lunatik: not loaded" ] ||
	fail "-V with the modules unloaded exited $status with '$out' on stdout and '$err' on stderr"
lunatik load || fail "the modules did not load again"
ktap_pass "-V with the modules unloaded exits 1, not loaded"

check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

