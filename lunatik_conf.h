/*
* SPDX-FileCopyrightText: (c) 2023-2026 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

#ifndef lunatik_conf_h
#define lunatik_conf_h

#define LUAI_UACNUMBER		LUA_INTEGER
#define LUA_NUMBER		LUA_INTEGER
#define LUA_NUMBER_FMT		LUA_INTEGER_FMT

#define l_randomizePivot(L)	(~0)

#ifdef __KERNEL__
#include <linux/random.h>
#define luai_makeseed(L)		get_random_u32()

#undef lua_getlocaledecpoint
#define lua_getlocaledecpoint()		('.')

__printf(1, 2) void lunatik_printk(const char *fmt, ...);

#define lua_writestring(s,l)		lunatik_printk(KERN_CONT "%s",(s))
#define lua_writeline()			lunatik_printk(KERN_CONT "\n")
#define lua_writestringerror(...)	lunatik_printk(KERN_ERR KERN_CONT __VA_ARGS__)

/* see https://www.gnu.org/software/libc/manual/html_node/Atomic-Types.html */
#define l_signalT	int

/* frame size shouldn't be larger than 1024 bytes; thus, LUAL_BUFFERSIZE
 * must be adjusted for the stack of functions that use luaL_Buffer */
#undef LUAL_BUFFERSIZE
#define LUAL_BUFFERSIZE		(256) /* {laux,load,lstr,ltab,lutf8}lib.c */

#ifdef lauxlib_c
#define panic	lua_panic
#endif

#include <linux/module.h>
#include "lunatik_prefix.h"
#ifdef MODULE /* see https://lwn.net/Articles/813350/ */
void *lunatik_lookup(const char *symbol);
#define lsys_loadlib(l)		__symbol_get((l))
#define lsys_unloadlib(l)	symbol_put_addr((l))
#else
#include <linux/kallsyms.h>
#define lunatik_lookup(s)	((void *)kallsyms_lookup_name((s)))
#define lsys_loadlib(l)		lunatik_lookup(l)
#define lsys_unloadlib(l)
#endif

#define lsys_sym(L,l,s)		((lua_CFunction)(l))

typedef struct lua_State lua_State;

const char *lua_pushfstring(lua_State *L, const char *fmt, ...);

static inline void *lsys_load(lua_State *L, const char *symbol, int seeglb)
{
	void *lib;
	(void)(seeglb); /* not used */
	if ((lib = lsys_loadlib(symbol)) == NULL)
		lua_pushfstring(L, "%s not found in kernel symbol table", symbol);
	return lib;
}

int lunatik_loadfile(lua_State *L, const char *filename, const char *mode);
#define luaL_loadfilex(L,f,m)	lunatik_loadfile((L),(f),(m))

#undef LUA_ROOT
#define LUA_ROOT	"/lib/modules/lua/"

#undef LUA_PATH_DEFAULT
#define LUA_PATH_DEFAULT  LUA_ROOT"?.lua;" LUA_ROOT"?/init.lua"

#undef LUAI_MAXSTACK
#define LUAI_MAXSTACK  200

#define MAXCCALLS  32	/* lstrlib's pattern nesting, sized for the kernel stack */

long long lunatik_maxccalls(lua_State *L, unsigned int count);
#define LUAI_MAXCCALLS	lunatik_maxccalls(L, getCcalls(L))

int *lunatik_errno(lua_State *L);

unsigned int luaS_hash(const char *str, size_t l, unsigned int seed); /* required by luarcu */
#define	lunatik_hash(str, l, seed)	luaS_hash((str), (l), (seed))

#define LUNATIK_GCCOUNT	/* LUA_GCCOUNT in bytes, instead of Kbytes */

#if defined(lcode_c) || defined(ldebug_c) || defined(llex_c) || defined(lparser_c) || defined(lstate_c)
#ifdef current /* defined by asm/current.h */
#undef current /* conflicts with Lua namespace */
#endif
#endif

/* below the kernel headers, which name a parameter errno */
#if defined(lauxlib_c) || defined(liolib_c)
#define errno	(*lunatik_errno(L))
#elif defined(loadlib_c)
#define errno	((int){0}) /* readable() has no L, and reads no errno */
#endif

#endif /* __KERNEL__ */

#endif

