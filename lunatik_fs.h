/*
* SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

#ifndef lunatik_fs_h
#define lunatik_fs_h

#include <linux/version.h>

/*
* v7.3 and later: a kernel thread's root is an empty filesystem, so it looks a path up from PID 1's;
* call must not raise, since a longjmp skips the __cleanup that gives current->fs back
*/
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(7, 3, 0))
#include <linux/fs_struct.h>
#include <linux/kthread.h>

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

#endif

