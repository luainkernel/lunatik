/*
* SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

#ifndef lunatik_fs_h
#define lunatik_fs_h

#include <linux/fs.h>
#include <linux/namei.h>
#include <linux/version.h>

/* v7.3 and later: a kernel thread's root is an empty filesystem, so it looks a path up from PID 1's */
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 3, 0))
#include <linux/fs_struct.h>
#include <linux/kthread.h>

/* call must not raise: a longjmp skips the restore of the thread's own root */
#define lunatik_initfs(call)			\
({						\
	typeof(call) __ret;			\
	if (tsk_is_kthread(current)) {		\
		scoped_with_init_fs()		\
			__ret = (call);		\
	}					\
	else					\
		__ret = (call);			\
	__ret;					\
})
#else
#define lunatik_initfs(call)	(call)
#endif

/* not a macro: lunatik_verify() passes lua_pushfstring() as path, which must not raise inside lunatik_initfs() */
static inline struct file *lunatik_openfile(const char *path, int flags, umode_t mode)
{
	return lunatik_initfs(filp_open(path, flags, mode));
}

#define lunatik_kernpath(pathname, flags, path)	lunatik_initfs(kern_path((pathname), (flags), (path)))

/* the FILE of include/stdio.h, whose macros hand &errno to the calls below */
typedef struct {
	struct file *filp;
	loff_t pos;
	int bufpos;
	int buflen;
	int err;	/* errno of a failed read, which ferror() reports */
	int eof;
	int unget;	/* -1 = empty, 0-255 = pushed-back char */
	char buf[512];
} lunatik_file_t;

lunatik_file_t *lunatik_fopen(const char *path, const char *mode, int *err);
int lunatik_fclose(lunatik_file_t *f, int *err);
size_t lunatik_fwrite(const void *ptr, size_t sz, size_t nmemb, lunatik_file_t *f, int *err);
loff_t lunatik_ftell(lunatik_file_t *f);
int lunatik_fseek(lunatik_file_t *f, loff_t off, int whence, int *err);

#endif

