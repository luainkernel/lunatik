#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# crypto.skcipher(), crypto.aead() and crypto.comp() take a copy of their input in one kmalloc
# block: a scatterlist maps linear memory, and a process runtime's strings come from kvmalloc, which
# hands out vmalloc memory past a page whenever kmalloc fails and always past KMALLOC_MAX_SIZE.
#
# Data of two pages and a block, and associated data of two pages and a byte, go through the copy
# whole: cbc(aes) over the data matches cbc(aes) over each page chained by its last block, gcm(aes)
# seals the data into what ctr(aes) gives from the second counter and opens it back under the
# associated data, and a byte flipped in the last page of either fails the tag. lz4 compresses data
# of a page and a block, and lz4 and deflate data of 128 KiB, to fewer bytes and decompress it back
# whole. Past 128 KiB, 131073 bytes both shrink, and 131072 bytes of cbc(aes) ciphertext neither can,
# given an output of the codec's worst case, LZ4_COMPRESSBOUND or zlib.h's deflateBound, raise EINVAL
# on 6.14 and earlier, where scomp bounds the input and the output by its 128 KiB scratch, which the
# case reads as SCOMP_SCRATCH_SIZE from linux.crypto, generated from the kernel's headers, and
# round-trip on 6.15 and later, whose headers declare none, the ciphertext's output past 128 KiB as
# well. The EINVAL is asked of lz4-scomp and deflate-scomp, since a hardware engine's deflate outranks
# scomp's and has no such bound. Each call of the cases of 128 KiB and past it asks for a kmalloc block past
# 128 KiB, of order 6 or 7 on 4 KiB pages, and each of skcipher's over two pages and a block, in its
# own case and in aead's, asks for one of order 2 with GFP_ATOMIC, which reclaims nothing. The page
# allocator gives up on either where memory is fragmented: the call then raises "not enough memory",
# as the classes document below KMALLOC_MAX_SIZE too, and the case reports a skip naming the block,
# which this script prints under its verdict, rather than a failure. Where the kernel serves no
# deflate, deflate's cases alone report a skip, which names it. A string past KMALLOC_MAX_SIZE,
# which kvmalloc always takes from
# vmalloc, is refused with "not enough memory" as the data of skcipher's encrypt and decrypt, of
# aead's and of comp's compress and decompress, as aead's associated data and as the output size of
# comp's, whose block holds the output too, and run_test reads no WARNING in dmesg, the copy asking
# kmalloc for none. This script writes the page size, KMALLOC_MAX_SIZE, which lib.sh's kmalloc_max
# reads from /proc/buddyinfo, into large_sizes.lua for the case.
#
# A build that maps the string itself hands the cipher a struct page virt_to_page() made up from a
# vmalloc address, which arm64 reads when the walk flushes a page it wrote, an oops under the
# runtime's lock. The case runs only when the loaded luacrypto lists the copy's allocator,
# luacrypto_newbuffer, in /proc/kallsyms, and skips where the kernel serves cbc(aes), gcm(aes),
# ctr(aes) or lz4 not at all, which the script allocates before its cases and names, and where the
# kernel's configuration lacks CONFIG_CRYPTO_SKCIPHER2, CONFIG_CRYPTO_AEAD2 or CONFIG_CRYPTO_ACOMP2,
# without which a constructor it calls raises EOPNOTSUPP.
#
# Usage: sudo bash tests/crypto/large.sh

SCRIPT=tests/crypto/large
MODULE=luacrypto
COPY=luacrypto_newbuffer
SIZES=/lib/modules/lua/tests/crypto/large_sizes.lua

source "$(dirname "$(readlink -f "$0")")/../lib.sh"

cleanup() {
	lunatik stop "$SCRIPT" > /dev/null 2>&1
	rm -f "$SIZES"
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 1

grep -Eq " $COPY[[:space:]]\[$MODULE\]$" /proc/kallsyms 2> /dev/null || {
	ktap_skip "crypto/large: the loaded $MODULE does not list $COPY: it would map a vmalloc string"
	ktap_totals
	exit 0
}

page=$(getconf PAGESIZE)
printf 'return {page = %d, kmalloc = %d}\n' "$page" "$(kmalloc_max)" > "$SIZES"

if option=$(lacking CONFIG_CRYPTO_SKCIPHER2 CONFIG_CRYPTO_AEAD2 CONFIG_CRYPTO_ACOMP2); then
	ktap_skip "crypto/large: needs $option"
else
	served_case "crypto/large" run_test "$SCRIPT"
	skipped=$(dmesg_since | grep -oE "SKIP	.*") && comment "$skipped"
fi
ktap_totals

