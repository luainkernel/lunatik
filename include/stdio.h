/*
* SPDX-FileCopyrightText: (c) 2023-2026 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

/* Kernel-space FILE implementation for lua/liolib.c, backed by VFS */

#ifndef lunatik_stdio_h
#define lunatik_stdio_h

#include <linux/printk.h>
#include <linux/fs.h>
#include <linux/slab.h>

#define BUFSIZE			(512)
#define EOF			(-1)
#define fopen(p, m)		lunatik_fopen((p), (m), &errno)
#define fclose(f)		lunatik_fclose((f), &errno)
#define fwrite(p, s, n, f)	lunatik_fwrite((p), (s), (n), (f), &errno)
#define feof(f)			((f)->eof)
#define ferror(f)		((errno = (f)->err) != 0)
#define clearerr(f)		((f)->eof = 0, (f)->err = 0)
#define fflush(f)		(0)
#define haspos(f)		((f)->filp->f_mode & FMODE_LSEEK && (f)->pos > 0)
#define bufempty(f)		((f)->bufpos >= (f)->buflen && unlikely(fill(f) == 0))

#define l_getc(f)		getc(f)
#define l_lockfile(f)		((void)(f))
#define l_unlockfile(f)		((void)(f))
#define l_fseek(f, o, w)	seek((f), (o), (w), &errno)
#define l_ftell(f)		tell(f)
#define l_seeknum		loff_t

typedef struct {
	struct file *filp;
	loff_t pos;
	int bufpos;
	int buflen;
	int err;	/* errno of a failed read, which ferror() reports */
	int eof;
	int unget;	/* -1 = empty, 0-255 = pushed-back char */
	char buf[BUFSIZE];
} FILE;

static inline FILE *lunatik_fopen(const char *path, const char *mode, int *err)
{
	if (unlikely(!mode))
		return NULL;

	int flags;
	switch (mode[0]) {
	case 'r':
		flags = (mode[1] == '+') ? O_RDWR : O_RDONLY;
		break;
	case 'w':
		flags = (mode[1] == '+') ? O_RDWR | O_CREAT | O_TRUNC
				 : O_WRONLY | O_CREAT | O_TRUNC;
		break;
	case 'a':
		flags = (mode[1] == '+') ? O_RDWR | O_CREAT | O_APPEND
				 : O_WRONLY | O_CREAT | O_APPEND;
		break;
	default:
		return NULL;
	}

	FILE *f = kzalloc(sizeof(FILE), GFP_KERNEL);
	if (unlikely(!f)) {
		*err = ENOMEM;
		return NULL;
	}

	f->filp = filp_open(path, flags, 0666);
	if (unlikely(IS_ERR(f->filp))) {
		*err = -PTR_ERR(f->filp);
		kfree(f);
		return NULL;
	}
	f->unget = -1;
	return f;
}

static inline int lunatik_fclose(FILE *f, int *err)
{
	int ret = filp_close(f->filp, NULL);
	kfree(f);
	*err = -ret;
	return ret ? EOF : 0;
}

static inline int fill(FILE *f)
{
	ssize_t n = f->filp->f_mode & FMODE_READ ?
		kernel_read(f->filp, f->buf, BUFSIZE, &f->pos) : -EBADF;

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

static inline loff_t tell(FILE *f)
{
	int unread = f->buflen - f->bufpos + (f->unget >= 0);

	return max(0LL, f->pos - unread); /* a read may fill buf and not move pos, e.g. /dev/urandom's */
}

static inline void setpos(FILE *f, loff_t pos)
{
	f->pos = pos;
	f->bufpos = 0;
	f->buflen = 0;
	f->unget = -1;
}

static inline size_t lunatik_fwrite(const void *ptr, size_t sz, size_t nmemb, FILE *f, int *err)
{
	size_t total;
	if (unlikely(sz == 0 || (total = sz * nmemb) == 0))
		return 0;

	if (f->filp->f_mode & FMODE_WRITE && haspos(f))
		setpos(f, tell(f));

	size_t done = 0;
	while (done < total) {
		ssize_t n = f->filp->f_mode & FMODE_WRITE ?
			kernel_write(f->filp, (const char *)ptr + done, total - done, &f->pos) : -EBADF;
		if (unlikely(n <= 0)) {
			*err = (int)-n;
			break;
		}
		done += n;
	}
	return done / sz;
}

static inline int seek(FILE *f, loff_t off, int whence, int *err)
{
	bool moves = off || whence != SEEK_CUR; /* file:seek() asks for the position alone */

	/* SEEK_CUR counts from f_pos, which reads leave; a seq_file asked where they ended keeps its content */
	f->filp->f_pos = moves ? tell(f) : f->pos;

	loff_t ret = vfs_llseek(f->filp, off, whence);

	if (unlikely(ret < 0)) {
		*err = (int)-ret;
		return -1;
	}

	if (moves)
		setpos(f, ret);
	return 0;
}

#endif

