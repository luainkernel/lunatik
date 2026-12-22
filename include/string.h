/*
* SPDX-FileCopyrightText: (c) 2023-2026 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

#ifndef lunatik_string_h
#define lunatik_string_h

#include <linux/string.h>
#include <linux/version.h>

#if (LINUX_VERSION_CODE >= KERNEL_VERSION(6, 7, 0))
#include <linux/errname.h>
#define strerror(n)	(errname(n) ?: "unknown")
#else
#include <linux/err.h>
#include <linux/kernel.h>

static inline char *strerror_r(int n, char *buf, size_t len)
{
	snprintf(buf, len, "%pe", ERR_PTR(-n)); /* %pe keeps the sign, e.g. "-ENOENT" */
	return buf[1] == 'E' ? buf + 1 : "unknown";
}
#define strerror(n)	strerror_r((n), (char[32]){0}, 32) /* runtimes would share a static buffer */
#endif

#define strcoll(l,r)	strcmp((l),(r))

#endif

