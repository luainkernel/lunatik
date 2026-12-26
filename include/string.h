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
#define STRERRORSIZE	(32)
#define strerror(n)	lunatik_strerror((char[STRERRORSIZE]){0}, (n))

static inline const char *lunatik_strerror(char *buf, int n)
{
	snprintf(buf, STRERRORSIZE, "%pe", ERR_PTR(-n)); /* %pe keeps the sign, e.g. "-ENOENT" */
	return buf[1] == 'E' ? buf + 1 : "unknown";
}
#endif

#define strcoll(l,r)	strcmp((l),(r))

#endif

