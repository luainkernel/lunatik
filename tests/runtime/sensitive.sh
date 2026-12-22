#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Memory a runtime that called lunatik.sensitive() frees reaches the kernel's allocator zeroed.
#
# The same scripts run twice, first with no call, where each row's block must reach the kernel's free
# with its bytes, which shows the probe sees them, and then with the call, where none may. A row's
# bytes are one byte repeated, another one in each run and none of them a poison of the kernel's,
# built by the script as it runs: this script writes each row's into sensitive_config.lua, with
# whether to call.
#
# Kprobes on kfree and on vfree, in a trace instance of the test's own, read the word 64 bytes into
# each block as the kernel receives it, past the item a free that is put off writes there and before
# init_on_free zeroes it, so the test holds whatever the kernel was booted with. The one on vfree
# reads two more: the word past the size the kept row's block shrinks to, and the function of that
# item, by the addresses /proc/kallsyms gives the core's two.
#
# sensitive.lua, a process runtime, calls first and then frees a collected string; a collected string
# a page past KMALLOC_MAX_SIZE, which kvmalloc takes from vmalloc; the buffer table.concat grows, a
# block for each size; the end of a vmalloc'd data it shrinks to a size kmalloc refuses, so that the
# block stays, its smaller size the one a later free names; the page it reads sensitive_loaded.lua
# through, a file this script writes with the bytes in a comment; the buffer io reads a file through,
# which io zeroes for every runtime, so the run with no call asks nothing of that row; and, as it
# stops, a string it holds.
# It resumes a softirq runtime, which drops a string its body built after the call, and a hardirq one,
# which calls in its callback and there drops a vmalloc'd string its body built before: that free is
# put off to a kernel worker, which this script awaits in /proc/vmallocinfo, and the item row reads
# that it left no item in the block.
#
# sensitive_crypto.lua frees the plaintext gcm(aes) returns, the associated data an encryption leaves
# in its buffer past the tag it returns, and the buffer of a decryption the kernel refuses. Its rows
# skip where the kernel's configuration lacks the algorithm.
#
# Usage: sudo bash tests/runtime/sensitive.sh

SCRIPT="tests/runtime/sensitive"
CRYPTO="tests/runtime/sensitive_crypto"
CONFIG="/lib/modules/lua/tests/runtime/sensitive_config.lua"
LOADED="/lib/modules/lua/tests/runtime/sensitive_loaded.lua"
READ="/lib/modules/lua/tests/runtime/sensitive_read"
KFREE="lunatik_sensitive/kfree"
VFREE="lunatik_sensitive/vfree"
FINALIZERS='lunatik_kvfree(sensitive)?deferred'
OFFSET=64
FILLED=512 # bytes of the loaded file's comment, which a page holds whole, and io's buffer of the read file's
CONTROL=0xd0 # a row's byte is its place in ROWS past this one with no call, and past the next with it
CALLED=0xe0

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

INSTANCE="$TRACING/instances/${KFREE%%/*}"

ROWS=(collected vmalloc grown kept loaded read held softirq hardirq result past failed)
CRYPTO_ROWS=" result past failed "
declare -A TITLES=(
	[collected]="a collected string is zeroed"
	[vmalloc]="a collected string of vmalloc's is zeroed"
	[grown]="each block a buffer outgrows is zeroed"
	[kept]="the end a vmalloc'd block gives up as it shrinks in place is zeroed"
	[loaded]="the page a file is loaded through is zeroed"
	[read]="the buffer a file is read through is zeroed"
	[held]="a string held as the runtime stops is zeroed"
	[softirq]="a string a softirq runtime collects is zeroed"
	[hardirq]="a block a hardirq runtime built before its call, whose free is put off, is zeroed"
	[result]="the string a crypto call returns is zeroed"
	[past]="what a crypto call leaves past the string it returns is zeroed"
	[failed]="the buffer of a crypto call the kernel fails is zeroed"
)

cleanup()
{
	lunatik stop "$SCRIPT" > /dev/null 2>&1
	lunatik stop "$CRYPTO" > /dev/null 2>&1
	kprobe_remove "$KFREE"
	kprobe_remove "$VFREE"
	rm -f "$CONFIG" "$LOADED" "$READ"
}

# byte <base> <i>: the byte of row <i> in the run whose bytes follow <base>
byte() { echo $(($1 + $2 + 1)); }
# word <byte>: the word of that byte repeated, as the kprobes print it
word() { printf '0x'; printf '%02x' "$1" "$1" "$1" "$1" "$1" "$1" "$1" "$1"; }

# configure <base> <sensitive>: writes what the scripts of a run read
configure()
{
	local i

	{
		echo "return {vmalloc = $((kmalloc + page)), page = $page, offset = $OFFSET, sensitive = $2,"
		echo "read = '$READ', bytes = {"
		for i in "${!ROWS[@]}"; do
			echo "	${ROWS[$i]} = $(byte "$1" "$i"),"
			[ "${ROWS[$i]}" != loaded ] || fill "$(byte "$1" "$i")" > "$LOADED"
			[ "${ROWS[$i]}" != read ] || fill "$(byte "$1" "$i")" > "$READ"
		done
		echo "}}"
	} > "$CONFIG"
}

# fill <byte>: a Lua file that holds the byte in a comment
fill()
{
	printf -- '-- '
	head -c "$FILLED" /dev/zero | LC_ALL=C tr '\0' "\\$(printf %03o "$1")"
	printf '\nreturn true\n'
}

# the blocks past KMALLOC_MAX_SIZE the runtimes' allocator holds from vmalloc
held() { awk -v size="$kmalloc" '$3 ~ /^lunatik_alloc\+/ && $2 > size' /proc/vmallocinfo | wc -l; }
freed() { [ "$(held)" -eq 0 ]; }

# free <base> <sensitive>: runs the scripts to their stop, the trace holding that run's frees alone
free()
{
	configure "$1" "$2"
	echo > "$INSTANCE/trace"
	run_script "$SCRIPT"
	lunatik stop "$SCRIPT" > /dev/null 2>&1
	if [ -z "$lacked" ]; then
		run_script "$CRYPTO"
		lunatik stop "$CRYPTO" > /dev/null 2>&1
	fi
	awaited freed || fail "$(held) vmalloc'd blocks the runtimes freed are still allocated"
}

skipped() { [ -n "$lacked" ] && [[ "$CRYPTO_ROWS" == *" $1 "* ]]; }
# seen <row> <base>: how many blocks reached the kernel with the row's bytes
seen()
{
	local i

	for i in "${!ROWS[@]}"; do
		[ "${ROWS[$i]}" != "$1" ] || grep -cE "[wt]=$(word "$(byte "$2" "$i")")( |\$)" "$INSTANCE/trace"
	done
}
# how many blocks reached vfree with the item their free was put off by
items() { grep -cE "i=(${finalizers// /|})( |\$)" "$INSTANCE/trace"; }

# the filter of an event: either run's word of any row in <field>, for each <field>
filter()
{
	local i base field terms=()

	for field; do
		for base in $CONTROL $CALLED; do
			for i in "${!ROWS[@]}"; do
				terms+=("$field == $(word "$(byte "$base" "$i")")")
			done
		done
	done
	printf '%s' "${terms[0]}"
	printf ' || %s' "${terms[@]:1}"
}

trap cleanup EXIT
cleanup

page=$(getconf PAGESIZE)
kmalloc=$(kmalloc_max)
long=$(getconf LONG_BIT)
finalizers=$(awk -v name="^$FINALIZERS\$" '$1 !~ /^0+$/ && $3 ~ name && $4 == "[lunatik]" { print "0x" $1 }' \
	/proc/kallsyms | sed 's/^0x0*/0x/' | xargs)
lacked=$(lacking CONFIG_CRYPTO_AEAD2 CONFIG_CRYPTO_GCM CONFIG_CRYPTO_AES)

[ -n "$finalizers" ] || skip_script "the loaded core puts no free off"
kprobe_place "$KFREE" "kfree w=+$OFFSET(\$arg1):x64" || skip_script "couldn't place a kprobe on kfree"
tail=$((kmalloc + page + OFFSET))
item=$((long / 8)) # the function of a lunatik_defer_t, past its link
kprobe_place "$VFREE" "vfree p=\$arg1:x$long w=+$OFFSET(\$arg1):x64 t=+$tail(\$arg1):x64 i=+$item(\$arg1):x$long" ||
	skip_script "couldn't place a kprobe on vfree"
echo "$(filter w)" > "$INSTANCE/events/$KFREE/filter" # in one write, as the kernel parses it
# a vfree(NULL) prints what an earlier event left where the words go
echo "p != 0 && ($(filter w t) || i == ${finalizers// / || i == })" > "$INSTANCE/events/$VFREE/filter"

ktap_header
ktap_plan $((${#ROWS[@]} + 3))

mark_dmesg
free "$CONTROL" false
missed=""
for row in "${ROWS[@]}"; do
	[ "$row" = read ] || skipped "$row" || [ "$(seen "$row" "$CONTROL")" -gt 0 ] || missed="$missed $row"
done
[ "$(items)" -gt 0 ] || missed="$missed item"
if [ -z "$missed" ]; then
	ktap_pass "a runtime that does not call lunatik.sensitive() frees its blocks with their bytes"
else
	ktap_fail "a runtime that does not call lunatik.sensitive() frees its blocks with their bytes"
	comment "the kprobes read none in:$missed"
fi

free "$CALLED" true
for row in "${ROWS[@]}"; do
	if skipped "$row"; then
		ktap_skip "${TITLES[$row]}: needs $lacked"
	elif [ "$(seen "$row" "$CALLED")" -eq 0 ]; then
		ktap_pass "${TITLES[$row]}"
	else
		ktap_fail "${TITLES[$row]}"
	fi
done
if [ "$(items)" -eq 0 ]; then
	ktap_pass "a block whose free is put off holds no item of the core's"
else
	ktap_fail "a block whose free is put off holds no item of the core's"
fi

check_dmesg && ktap_pass "no Lua errors in kernel"

ktap_totals

