#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Builds, in the empty directory <dir>, the headers libc-only.cases reads: under master/include those of
# 898b7345a, and under at3020/include the lines of #3020's head, 0caa40ac9, that define a name of its own,
# with the lines around them, which master does not hold, and under nogcc a PATH without gcc.
#
# Usage: bash tools/checks/cases/libc-only.fixture.sh <dir>

tree=$(git -C "$(dirname "$0")" rev-parse --show-toplevel) || exit 1
base=898b7345a8b67e2460c9ceeff72277babacfc463
mkdir -p "$1/master/include/klibc" "$1/at3020/include" "$1/nogcc" || exit 1
ln -s "$(command -v bash)" "$(command -v timeout)" "$1/nogcc" || exit 1
for header in $(git -C "$tree" ls-tree -r --name-only "$base" include); do
	git -C "$tree" show "$base:$header" > "$1/master/$header" || exit 1
done

cat > "$1/at3020/include/stdio.h" <<'HEADER'
#define fopen(p, m)		lunatik_fopen((p), (m), &errno)
#define fclose(f)		lunatik_fclose((f), &errno)
#define fwrite(p, s, n, f)	lunatik_fwrite((p), (s), (n), (f), &errno)
#define feof(f)			((f)->eof)
#define ferror(f)		((errno = (f)->err) != 0)
#define l_fseek(f, o, w)	seek((f), (o), (w), &errno)

static inline FILE *lunatik_fopen(const char *path, const char *mode, int *err)
{
}

static inline int lunatik_fclose(FILE *f, int *err)
{
}

static inline size_t lunatik_fwrite(const void *ptr, size_t sz, size_t nmemb, FILE *f, int *err)
{
}

static inline int seek(FILE *f, loff_t off, int whence, int *err)
{
}
HEADER

cat > "$1/at3020/include/string.h" <<'HEADER'
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(6, 7, 0))
#include <linux/errname.h>
#define strerror(n)	(errname(n) ?: "unknown")
#else
#include <linux/err.h>
#include <linux/kernel.h>
#define STRERRORSIZE	(32)
#define strerror(n)	lunatik_strerror((char[STRERRORSIZE]){0}, (n))

static inline const char *lunatik_strerror(char *buf, int n)
{
	snprintf(buf, STRERRORSIZE, "%pe", ERR_PTR(-n)); /* %pe keeps the sign, e.g. "-ENOENT" */
	return buf[1] == 'E' ? buf + 1 : "unknown";
}
#endif
HEADER

