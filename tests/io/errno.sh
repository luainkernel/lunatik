#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# A failed file operation answers the errno's name, as its message, and the errno, positive as
# linux.errno holds it, for each operation by the failures a file system gives it. The files are on
# a tmpfs of the test's own, of 256 KiB and mounted nodev:
# - io.open and io.lines of a missing file, ENOENT, which io.lines raises;
# - io.open of a device node, EACCES even for root on a nodev mount;
# - io.open of a directory to write, EISDIR, and a read of one, which opens, EINVAL in each format,
#   raised at the first iteration by io.lines and file:lines;
# - a read, in each format and by file:lines, of a file opened to write or to append, and a write to
#   one opened to read, EBADF, after which the read goes on from where it was. Left to the kernel, the
#   read is EINVAL and the write EBADF, both beside a WARNING printed once a boot, so in a boot that
#   printed it check_dmesg proves nothing of them. The write at the largest position is EINVAL
#   there, with no WARNING, so in every boot its errno fails the case where that write reaches the
#   kernel;
# - file:write past the end of the mount, ENOSPC and the count of the bytes the file then holds, of
#   a write that stops part way and of one that finds no room for its first byte, after which
#   file:flush and file:close succeed;
# - file:seek to a negative position, from the start and from where the script is, and past the
#   largest one, EINVAL, and in a FIFO, ESPIPE, after which the read goes on from where it was;
# - each method on a closed file raises "attempt to use a closed file", with no errno.
#
# Usage: sudo bash tests/io/errno.sh

SCRIPT="tests/io/errno"
SCRATCH="/tmp/lunatik-io-errno"
MOUNT="$SCRATCH/mnt"
CASES=("open missing" "open denied" "open directory" "lines missing" "lines directory" "read directory"
	"read write-only" "write part way" "write full" "write read-only" "seek negative" "seek fifo" "closed file")

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" 2>/dev/null
	umount "$MOUNT" 2>/dev/null
	rm -rf "$SCRATCH"
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan $((${#CASES[@]} + 1))

mkdir -p -m 0700 "$MOUNT"
mount -t tmpfs -o size=256K,nodev,mode=0700 lunatik-io "$MOUNT" 2>/dev/null || skip_script "io/errno: no tmpfs to fill"
mkdir "$MOUNT/dir"
mkfifo "$MOUNT/fifo"
mknod "$MOUNT/node" c 1 3 || fail "io/errno: couldn't make a device node"

mark_dmesg
run_script "$SCRIPT"
lunatik stop "$SCRIPT" 2>/dev/null

for name in "${CASES[@]}"; do
	passed "$name" && ktap_pass "io/errno: $name" || ktap_fail "io/errno: $name"
done
check_dmesg && ktap_pass "io/errno: no Lua errors, kernel warnings or oopses"

ktap_totals

