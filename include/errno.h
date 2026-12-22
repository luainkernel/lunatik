/*
* SPDX-FileCopyrightText: (c) 2023-2026 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

#ifndef lunatik_errno_h
#define lunatik_errno_h

#if defined(lauxlib_c) || defined(liolib_c)
#include <lunatik.h>
#define errno	(lunatik_runtimeof(lunatik_toruntime(L))->errno)
#elif defined(loadlib_c)
#include <linux/sched/signal.h> /* names a parameter errno, so it comes before the macro */
#define errno	((int){0}) /* readable() has no L, and reads no errno */
#endif

#endif

