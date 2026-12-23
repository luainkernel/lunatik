/*
* SPDX-FileCopyrightText: (c) 2023-2026 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

/* Kernel-space FILE implementation for lua/liolib.c, backed by VFS */

#ifndef lunatik_stdio_h
#define lunatik_stdio_h

#include <errno.h>

#include <linux/printk.h>
#include <linux/fs.h>

#include <lunatik_fs.h>

#define EOF			(-1)
#define fopen(p, m)		lunatik_fopen((p), (m), &errno)
#define fclose(f)		lunatik_fclose((f), &errno)
#define fwrite(p, s, n, f)	lunatik_fwrite((p), (s), (n), (f), &errno)
#define feof(f)			((f)->eof)
#define ferror(f)		((errno = (f)->err) != 0)
#define clearerr(f)		((f)->eof = 0, (f)->err = 0)
#define fflush(f)		(0)
#define bufempty(f)		((f)->bufpos >= (f)->buflen && unlikely(fill(f) == 0))

#define l_getc(f)		getc(f)
#define l_lockfile(f)		((void)(f))
#define l_unlockfile(f)		((void)(f))
#define l_fseek(f, o, w)	lunatik_fseek((f), (o), (w), &errno)
#define l_ftell(f)		lunatik_ftell(f)
#define l_seeknum		loff_t

typedef lunatik_file_t FILE;

static inline int fill(FILE *f)
{
	ssize_t n = f->filp->f_mode & FMODE_READ ?
		kernel_read(f->filp, f->buf, sizeof(f->buf), &f->pos) : -EBADF;

	f->bufpos = 0;
	if (unlikely(n <= 0)) {
		f->eof = (n == 0);
		if (n < 0)
			f->err = (int)-n;
		f->buflen = 0;
		return 0;
	}

	f->buflen = (int)n;
	return (int)n;
}

static inline int getc(FILE *f)
{
	if (unlikely(f->unget >= 0)) {
		int c = f->unget;
		f->unget = -1;
		return c;
	}

	return bufempty(f) ? EOF : (unsigned char)f->buf[f->bufpos++];
}

static inline int ungetc(int c, FILE *f)
{
	if (unlikely(c == EOF))
		return EOF;
	f->eof = 0;
	f->unget = c;
	return c;
}

static inline size_t fread(void *ptr, size_t sz, size_t nmemb, FILE *f)
{
	size_t total;
	if (unlikely(sz == 0 || (total = sz * nmemb) == 0))
		return 0;

	size_t done = 0;
	char *dst = (char *)ptr;
	if (unlikely(f->unget >= 0)) {
		dst[done++] = (char)f->unget;
		f->unget = -1;
	}

	while (done < total) {
		int avail = f->buflen - f->bufpos;
		if (unlikely(!(avail || (avail = fill(f)))))
			break;

		int n = (int)min_t(size_t, avail, total - done);
		memcpy(dst + done, f->buf + f->bufpos, n);
		f->bufpos += n;
		done += n;
	}
	return done / sz;
}

#endif

