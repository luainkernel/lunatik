#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# status and reload name a loaded module whose srcversion is not the installed
# file's, and only a loaded one. A modinfo first on the PATH that answers
# another srcversion stands for another build installed over the loaded one.
#
# - with the modules loaded from the installed build, status exits 0, names the
#   core loaded and no module as another build;
# - against another build, status names each module it reports loaded as not
#   the installed build, and reload loads the modules again and exits 1,
#   couldn't replace, naming the core;
# - with the modules unloaded, status against another build exits 0, names the
#   core not loaded and no module as another build, and unload exits 0 with
#   nothing printed; the modules are loaded again after it;
# - with a luadevice loaded that carries no srcversion, status names it alone as
#   not the installed build, and reload, while a file open on /dev/lunatik holds
#   it, exits 1, couldn't replace, naming it alone; once the file is closed,
#   reload loads the installed one. It is a copy of the installed file with that
#   .modinfo key spelled in capitals, which the kernel does not look up, so
#   /sys/module/luadevice has no srcversion. No other module links to luadevice,
#   so a held one keeps only the core from being replaced.
#   Skips where the installed file is compressed, and where the kernel refuses
#   a module without a valid signature.
#
# Usage: sudo bash tests/cli/builds.sh

STALE="is not the installed build"
REFUSAL="loaded from another build"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	lunatik reload 2>/dev/null
	[ -z "$ANOTHER" ] || rm -rf "$ANOTHER"
}
trap cleanup EXIT
cleanup

ANOTHER=$(mktemp -d)
printf '#!/bin/sh\necho filename: modinfo\necho srcversion: ANOTHER\n' > "$ANOTHER/modinfo"
chmod 755 "$ANOTHER/modinfo"

# the CLI against another build: every srcversion it reads for an installed file is not the loaded one
another() {
	PATH="$ANOTHER:$PATH" cli "$@"
}

# fails unless status exits 0 naming the core as given, and no module as another build
reported() {
	local core="$1"
	shift
	"$@" status
	[ "$status" -eq 0 ] && [ -z "$err" ] && grep -qx "lunatik $core" <<< "$out" && [[ "$out" != *"$STALE"* ]] ||
		fail "status exited $status with '$out' on stdout and '$err' on stderr, not 'lunatik $core'"
}

ktap_header
ktap_plan 5

mark_dmesg

reported "is loaded" cli
ktap_pass "status with the modules loaded from the installed build names the core loaded and no module as another build"

another status
loaded=$(sed -n 's/ is loaded$//p' <<< "$out")
[ "$status" -eq 0 ] && [ -n "$loaded" ] || fail "status against another build exited $status with '$out' and '$err'"
for m in $loaded; do
	grep -qx "$m $STALE" <<< "$out" || fail "status against another build did not name $m: '$out'"
done
another reload
[ "$status" -eq 1 ] && [[ "$err" == "lunatik: couldn't replace "*"lunatik: $REFUSAL" ]] ||
	fail "reload against another build exited $status with '$err' on stderr"
ktap_pass "against another build, status names each loaded module and reload exits 1, couldn't replace"

lunatik unload || fail "the modules did not unload"
reported "is not loaded" another
cli unload
[ "$status" -eq 0 ] && [ -z "$out" ] && [ -z "$err" ] ||
	fail "unload with the modules unloaded exited $status with '$out' on stdout and '$err' on stderr"
lunatik load || fail "the modules did not load again"
ktap_pass "with the modules unloaded, status names the core not loaded and none as another build, unload exits 0"

UNREADABLE="status names a loaded module that carries no srcversion, and reload exits 1, couldn't replace, while it is held"
installed=$(modinfo -n luadevice)
if [[ "$installed" != *.ko ]]; then
	ktap_skip "$UNREADABLE: $installed is compressed"
else
	LC_ALL=C sed 's/srcversion=/SRCVERSION=/' "$installed" > "$ANOTHER/luadevice.ko"
	lunatik unload && modprobe lunatik || fail "the core did not load alone"
	if ! refusal=$(LC_ALL=C insmod "$ANOTHER/luadevice.ko" 2>&1); then
		[[ "$refusal" == *"Key was rejected by service"* || "$refusal" == *"Operation not permitted"* ]] ||
			fail "the copy of luadevice did not load: $refusal"
		ktap_skip "$UNREADABLE: the kernel refuses a module without a valid signature"
	else
		lunatik load || fail "the modules did not load over the copy of luadevice"
		[ ! -e /sys/module/luadevice/srcversion ] || fail "the copy of luadevice carries a srcversion"
		cli status
		[ "$status" -eq 0 ] && [ "$(grep "$STALE" <<< "$out")" = "luadevice $STALE" ] ||
			fail "status over the copy of luadevice exited $status with '$out' and '$err'"
		cli reload 3< /dev/lunatik
		[ "$status" -eq 1 ] && [ "$err" = "lunatik: couldn't replace luadevice: $REFUSAL" ] ||
			fail "reload over the held copy of luadevice exited $status with '$err' on stderr"
		lunatik reload || fail "reload did not replace the copy of luadevice"
		ktap_pass "$UNREADABLE"
	fi
fi

check_dmesg && ktap_pass "no Lua errors, kernel warnings or oopses"

ktap_totals

