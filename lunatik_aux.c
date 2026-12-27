/*
* SPDX-FileCopyrightText: (c) 2023-2026 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

#define pr_fmt(fmt) KBUILD_MODNAME ": " fmt
#include <linux/fs.h>
#include <linux/security.h>
#include <linux/verification.h>
#include <linux/version.h>
#include <linux/sched/task_stack.h>
#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 7, 0)
#include <linux/errname.h>
#endif

#include <lua.h>
#include <lauxlib.h>

#include <lunatik.h>
#include "lunatik_core.h"

static int lunatik_readfile(lua_State *L)
{
	struct file *file = (struct file *)lua_touserdata(L, 1);
	loff_t pos = 0;
	luaL_Buffer B;
	ssize_t ret;

	luaL_buffinit(L, &B);
	do {
		lunatik_tryret(L, ret, kernel_read, file, luaL_prepbuffsize(&B, PAGE_SIZE), PAGE_SIZE, &pos);
		luaL_addsize(&B, ret);
	} while (ret > 0);
	luaL_pushresult(&B);
	return 1;
}

static int lunatik_pushfile(lua_State *L, struct file *file)
{
	lua_pushcfunction(L, lunatik_readfile);
	lua_pushlightuserdata(L, file);

	int status = lua_pcall(L, 1, 1, 0); /* a raise would leave the file open */

	filp_close(file, NULL);
	return status;
}

#ifdef CONFIG_SYSTEM_DATA_VERIFICATION
static bool lunatik_verify(lua_State *L, const char *filename, int ix)
{
	struct file *file = lunatik_openfile(lua_pushfstring(L, "%s.p7s", filename), O_RDONLY, 0600);
	int ret;

	if (IS_ERR(file))
		ret = PTR_ERR(file) == -ENOENT ? -ENODATA : PTR_ERR(file); /* as module_sig_check has it */
	else if (lunatik_pushfile(L, file) != LUA_OK)
		return false;
	else {
		size_t len, siglen;
		const char *script = lua_tolstring(L, ix, &len);
		const char *signature = lua_tolstring(L, -1, &siglen);

		ret = verify_pkcs7_signature(script, len, signature, siglen, VERIFY_USE_SECONDARY_KEYRING,
			VERIFYING_MODULE_SIGNATURE, NULL, NULL); /* mod_verify_sig's arguments */
	}

	if (ret != 0)
		lunatik_pusherrname(L, ret);
	return ret == 0;
}
#else
static bool lunatik_verify(lua_State *L, const char *filename, int ix)
{
	lunatik_pusherrname(L, -EOPNOTSUPP);
	return false;
}
#endif

static int lunatik_loadscript(lua_State *L, const char *filename, int ix, const char *mode)
{
	if (!lunatik_verify(L, filename, ix) && lunatik_islockeddown()) {
		const char *refusal = lua_pushfstring(L, "cannot verify %s: %s", filename, lua_tostring(L, -1));

		pr_notice_ratelimited("%s\n", refusal);
		return LUA_ERRFILE;
	}

	const char *chunkname = lua_pushfstring(L, "@%s", filename);
	size_t len;
	const char *script = lua_tolstring(L, ix, &len); /* the bytes verified, not the file again */

	return luaL_loadbufferx(L, script, len, chunkname, mode);
}

int lunatik_loadfile(lua_State *L, const char *filename, const char *mode)
{
	int scriptix = lua_gettop(L) + 1;
	struct file *file;
	int status;

	if (unlikely(lunatik_cannotsleep(L, lunatik_isready(lunatik_toruntime(L))))) {
		lua_pushliteral(L, LUNATIK_ERR_ARMED);
		return LUA_ERRFILE;
	}

	if (unlikely(filename == NULL)) {
		lua_pushfstring(L, "cannot open %s", filename);
		return LUA_ERRFILE;
	}

	if (IS_ERR(file = lunatik_openfile(filename, O_RDONLY, 0600))) {
		lua_pushfstring(L, "cannot open %s: ", filename);
		lunatik_pusherrname(L, PTR_ERR(file));
		lua_concat(L, 2);
		return LUA_ERRFILE;
	}

	if ((status = lunatik_pushfile(L, file)) != LUA_OK)
		return status;

	status = lunatik_loadscript(L, filename, scriptix, mode);
	lua_replace(L, scriptix);
	lua_settop(L, scriptix);
	return status;
}
EXPORT_SYMBOL(lunatik_loadfile);

#define LUNATIK_MAXCCALLS	200
#define LUNATIK_CSTACK		(THREAD_SIZE / 8 * 5)
#define LUNATIK_CSTACKMIN	(THREAD_SIZE / 16)
#define LUNATIK_CSTACKSLACK	(THREAD_SIZE / 8)
#define LUNATIK_CSTACKFLOOR	(THREAD_SIZE / 4)

/* Lua raises "C stack overflow" at count, "error in error handling" at 0, and neither at count + 1 */
long long lunatik_maxccalls(lua_State *L, unsigned int count)
{
	unsigned long cstack = lunatik_cstack(lunatik_toruntime(L));
	unsigned long room = current_stack_pointer - (unsigned long)task_stack_page(current);
	long used = cstack != 0 ? (long)(cstack - current_stack_pointer) : 0;

	if (room < THREAD_SIZE)
		used = max(used, (long)(LUNATIK_CSTACK + LUNATIK_CSTACKFLOOR - room));
	if (used < LUNATIK_CSTACK - LUNATIK_CSTACKMIN)
		return LUNATIK_MAXCCALLS;
	if (used < LUNATIK_CSTACK)
		return count + 1;
	return used < LUNATIK_CSTACK + LUNATIK_CSTACKSLACK ? count : 0;
}

void lunatik_pusherrname(lua_State *L, int err)
{
    err = abs(err);
#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 7, 0)
    const char *name = errname(err);
    lua_pushstring(L, name ? name : "unknown");
#else
    char buf[LUAL_BUFFERSIZE];
    snprintf(buf, sizeof(buf), "%pe", ERR_PTR(-err)); /* %pe keeps the sign, e.g. "-ENOENT" */
    lua_pushstring(L, buf[1] == 'E' ? buf + 1 : "unknown");
#endif
}
EXPORT_SYMBOL(lunatik_pusherrname);

void lunatik_printk(const char *fmt, ...)
{
#ifdef CONFIG_PRINTK /* vprintk_emit has no stub without it */
	va_list args;

	va_start(args, fmt);
	if (lunatik_isrunqueue())
		vprintk_emit(0, LOGLEVEL_SCHED, NULL, fmt, args); /* printk_deferred's call, which is not exported */
	else
		vprintk(fmt, args);
	va_end(args);
#endif
}
EXPORT_SYMBOL(lunatik_printk);

#ifdef MODULE /* see https://lwn.net/Articles/813350/ */
#include <linux/kprobes.h>

#include "lunatik_cfi.h"

static unsigned long (*__lunatik_lookup)(const char *) = NULL;

void lunatik_resolve(void)
{
#ifdef CONFIG_KPROBES
	struct kprobe kp = {.symbol_name = "kallsyms_lookup_name"};

	if (register_kprobe(&kp) != 0)
		return;

	__lunatik_lookup = (unsigned long (*)(const char *))lunatik_cfi_entry(kp.addr);
	unregister_kprobe(&kp);
#endif /* CONFIG_KPROBES */
}

void *__nocfi lunatik_lookup(const char *symbol)
{
	return __lunatik_lookup == NULL ? NULL : (void *)lunatik_cfi_call(__lunatik_lookup(symbol));
}
ANNOTATE_NOCFI_SYM(lunatik_lookup);
EXPORT_SYMBOL(lunatik_lookup);
#endif /* MODULE */

