/*
* SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

#include <linux/file.h>
#include <linux/slab.h>

#include "lunatik_fs.h"

#define lunatik_fhaspos(f)	((f)->filp->f_mode & FMODE_LSEEK && (f)->pos > 0)

lunatik_file_t *lunatik_fopen(const char *path, const char *mode, int *err)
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

	lunatik_file_t *f = kzalloc(sizeof(lunatik_file_t), GFP_KERNEL);
	if (unlikely(!f)) {
		*err = ENOMEM;
		return NULL;
	}

	f->filp = lunatik_openfile(path, flags, 0666);
	if (unlikely(IS_ERR(f->filp))) {
		*err = -PTR_ERR(f->filp);
		kfree(f);
		return NULL;
	}
	f->unget = -1;
	return f;
}

int lunatik_fclose(lunatik_file_t *f, int *err)
{
	get_file(f->filp);
	int ret = filp_close(f->filp, NULL);
	__fput_sync(f->filp); /* as close(2) does: the release filp_close leaves to fput is deferred */
	kfree(f);
	*err = -ret;
	return ret ? -1 : 0; /* EOF, as fclose answers */
}

loff_t lunatik_ftell(lunatik_file_t *f)
{
	int unread = f->buflen - f->bufpos + (f->unget >= 0);

	return max(0LL, f->pos - unread); /* a read may fill buf and not move pos, e.g. /dev/urandom's */
}

static inline void lunatik_fsetpos(lunatik_file_t *f, loff_t pos)
{
	f->pos = pos;
	f->bufpos = 0;
	f->buflen = 0;
	f->unget = -1;
}

size_t lunatik_fwrite(const void *ptr, size_t sz, size_t nmemb, lunatik_file_t *f, int *err)
{
	size_t total;
	if (unlikely(sz == 0 || (total = sz * nmemb) == 0))
		return 0;

	if (f->filp->f_mode & FMODE_WRITE && lunatik_fhaspos(f))
		lunatik_fsetpos(f, lunatik_ftell(f));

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

int lunatik_fseek(lunatik_file_t *f, loff_t off, int whence, int *err)
{
	bool moves = off || whence != SEEK_CUR; /* file:seek() asks for the position alone */

	/* reads and writes move f->pos, not f_pos; a query passes f->pos: another offset regenerates a seq_file */
	f->filp->f_pos = moves ? lunatik_ftell(f) : f->pos;

	loff_t ret = vfs_llseek(f->filp, off, whence);

	if (unlikely(ret < 0)) {
		*err = (int)-ret;
		return -1;
	}

	if (moves)
		lunatik_fsetpos(f, ret);
	return 0;
}

