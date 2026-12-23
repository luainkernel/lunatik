#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# The three kinds of mark, on a filesystem the test brings with it.
#
# A mount and a superblock mark reach every file they cover, so this test
# creates its own tmpfs under the scratch directory and marks that, never a
# filesystem the machine needs; it skips if the mount does not appear. Before
# 6.10 the binding has no mount kind: nomount.lua asserts only that mark and
# find refuse it with the message the binding documents, pointed at that same
# tmpfs rather than a filesystem the machine needs, and everything else skips
# there. The same tmpfs is bind
# mounted a second time, which is what separates the two kinds: a mount mark
# sees only the mount it was placed on, while a superblock mark sees the same
# inode opened through either. Both watches also mark $MOUNT/exempt for
# FS_MODIFY ignoring FS_OPEN, which exempts that file from the wider mark: its
# open must not arrive, while a second watch of mount.lua, which marks it for
# FS_OPEN, must get it.
#
# wide.lua then asks the watch for each of its three marks back, by path and
# kind, and leaves them installed when it returns; the shell unmounts under
# them before stopping the script: the kernel clears the marks of a mount it
# is destroying, and the watch's teardown has to walk them anyway. Before it
# returns, it sets the mask of a mount and of a superblock mark, each on a watch
# of its own, and asks for the mark back by its kind: mark:mask adds the mark
# again, and one added as an inode mark would be silent for the files below.
#
# Usage: sudo bash tests/fsnotify/kinds.sh

SCRIPT="tests/fsnotify/mount"
SB="tests/fsnotify/sb"
WIDE="tests/fsnotify/wide"
NOMOUNT="tests/fsnotify/nomount"
SCRATCH="/tmp/lunatik-fsnotify"
MOUNT="$SCRATCH/mnt"
BIND="$SCRATCH/bind"

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" 2>/dev/null
	lunatik stop "$SB" 2>/dev/null
	lunatik stop "$WIDE" 2>/dev/null
	lunatik stop "$NOMOUNT" 2>/dev/null
	umount "$BIND" 2>/dev/null
	umount "$MOUNT" 2>/dev/null
	rm -rf "$SCRATCH"
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 12

mkdir -p -m 0700 "$MOUNT" "$BIND"
: > "$SCRATCH/outside"

if ! mount -t tmpfs -o size=1M,mode=0700 lunatik-fsnotify "$MOUNT" 2>/dev/null || \
	! mountpoint -q "$MOUNT"; then
	skip_script "fsnotify/kinds: no tmpfs to mark"
fi

if ! printf '6.10\n%s\n' "$(uname -r)" | sort -CV; then
	mark_dmesg
	run_script "$NOMOUNT"
	refused=$(dmesg_since)
	lunatik stop "$NOMOUNT" 2>/dev/null

	found=$(echo "$refused" | grep -cF "fsnotify kinds test pass:")
	[ "$found" -eq 2 ] || \
		fail "the mount kind before 6.10: $(echo "$refused" | grep -F 'fsnotify kinds test' | tr '\n' ';')"
	errs=$(echo "$refused" | grep -E "$KTAP_ERRORS" || true)
	[ -n "$errs" ] && fail "Lua error in kernel: $errs"
	ktap_pass "mark and find refuse the mount kind before 6.10"

	skip_script "fsnotify/kinds: no mount kind before 6.10"
fi
ktap_skip "mark and find refuse the mount kind before 6.10: this kernel has it"

mkdir -p "$MOUNT/sub"
: > "$MOUNT/sub/inside"
: > "$MOUNT/exempt"

bound=yes
mount --bind "$MOUNT" "$BIND" 2>/dev/null || bound=no

mark_dmesg
run_script "$SCRIPT"
cat "$MOUNT/sub/inside" > /dev/null
cat "$SCRATCH/outside" > /dev/null
cat "$MOUNT/exempt" > /dev/null
[ "$bound" = yes ] && cat "$BIND/sub/inside" > /dev/null
mounted=$(dmesg_since)
lunatik stop "$SCRIPT" 2>/dev/null

mark_dmesg
run_script "$SB"
[ "$bound" = yes ] && cat "$BIND/sub/inside" > /dev/null
cat "$SCRATCH/outside" > /dev/null
cat "$MOUNT/exempt" > /dev/null
super=$(dmesg_since)
lunatik stop "$SB" 2>/dev/null

mark_dmesg
run_script "$WIDE"
umount "$BIND" 2>/dev/null
umount "$MOUNT" || fail "the tmpfs stayed busy while marked"
lunatik stop "$WIDE" 2>/dev/null
unmounted=$(dmesg_since)

echo "$mounted" | grep -qF "mount open $MOUNT/sub/inside" || \
	fail "no event for a file under the marked mount: $(echo "$mounted" | grep -F 'fsnotify kinds test')"
ktap_pass "a mount mark reports a file opened under its mount"

echo "$mounted" | grep -qF "mount open $SCRATCH/outside" && \
	fail "a mount mark reported a file outside its mount"
ktap_pass "a mount mark reports nothing outside its mount"

if [ "$bound" = yes ]; then
	echo "$mounted" | grep -qF "mount open $BIND/sub/inside" && \
		fail "a mount mark reported an open through another mount"
	ktap_pass "a mount mark reports nothing through another mount of the same filesystem"

	echo "$super" | grep -qF "sb open $BIND/sub/inside" || \
		fail "no event for a file opened through another mount: $(echo "$super" | grep -F 'fsnotify kinds test')"
	ktap_pass "a superblock mark reports a file opened through another mount"
else
	ktap_skip "a mount mark reports nothing through another mount of the same filesystem: no bind mount"
	ktap_skip "a superblock mark reports a file opened through another mount: no bind mount"
fi

echo "$super" | grep -qF "sb open $SCRATCH/outside" && \
	fail "a superblock mark reported a file on another filesystem"
ktap_pass "a superblock mark reports nothing on another filesystem"

echo "$mounted" | grep -qF "mount open $MOUNT/exempt" && \
	fail "a mount mark reported an open the file's own mark ignores"
ktap_pass "a mount mark reports nothing a file's mark of its watch ignores"

echo "$mounted" | grep -qF "other open $MOUNT/exempt" || \
	fail "no event through another watch for the exempt file: $(echo "$mounted" | grep -F 'fsnotify kinds test')"
ktap_pass "another watch reports what a file's mark ignores"

echo "$super" | grep -qF "sb open $MOUNT/exempt" && \
	fail "a superblock mark reported an open the file's own mark ignores"
ktap_pass "a superblock mark reports nothing a file's mark of its watch ignores"

found=$(echo "$unmounted" | grep -cF "fsnotify kinds test pass: find")
[ "$found" -eq 4 ] || \
	fail "find by kind: $(echo "$unmounted" | grep -F 'fsnotify kinds test' | tr '\n' ';')"
ktap_pass "find returns the mark of each kind, and nil for a kind not marked"

found=$(echo "$unmounted" | grep -cF "fsnotify kinds test pass: mask")
[ "$found" -eq 2 ] || \
	fail "a wider mark is not found by its kind after mask: $(echo "$unmounted" | grep -F 'fsnotify kinds test' | tr '\n' ';')"
ktap_pass "mark:mask keeps the kind of a mount and of a superblock mark"

errs=$(printf '%s\n%s\n%s\n' "$mounted" "$super" "$unmounted" | grep -E "$KTAP_ERRORS" || true)
[ -n "$errs" ] && fail "kernel error with mount and superblock marks: ${errs%%$'\n'*}"
ktap_pass "unmounting under an inode, a mount and a superblock mark raises no kernel error"

ktap_totals

