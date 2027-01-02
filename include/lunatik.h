/*
* SPDX-FileCopyrightText: (c) 2023-2027 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

/*
* The C API is what doc/capi.md documents: a lunatik_ or LUNATIK_ name this header, or one it
* includes, defines and that page leaves out is the core's own, and any release may change it.
*/

#ifndef lunatik_h
#define lunatik_h

#include <linux/mutex.h>
#include <linux/spinlock.h>
#include <linux/slab.h>
#include <linux/mm.h>
#include <linux/kref.h>
#include <linux/module.h>
#include <linux/sched.h>
#include <linux/jiffies.h>
#include <linux/version.h>
#include <linux/llist.h>
#include <linux/workqueue.h>

#include <lua.h>
#include <lauxlib.h>

#define LUNATIK_VERSION_MAJOR_N	5
#define LUNATIK_VERSION_MINOR_N	2
#define LUNATIK_VERSION_NUM	(LUNATIK_VERSION_MAJOR_N * 100 + LUNATIK_VERSION_MINOR_N)

#define LUNATIK_RELEASE	__stringify(LUNATIK_VERSION_MAJOR_N) "." __stringify(LUNATIK_VERSION_MINOR_N)
#define LUNATIK_VERSION	"Lunatik " LUNATIK_RELEASE

typedef u8 __bitwise lunatik_opt_t;
#define LUNATIK_OPT_IRQ		((__force lunatik_opt_t)(1U << 0))
#define LUNATIK_OPT_SOFTIRQ	(LUNATIK_OPT_IRQ | ((__force lunatik_opt_t)(1U << 1))) /* netfilter, XDP */
#define LUNATIK_OPT_HARDIRQ	(LUNATIK_OPT_IRQ | ((__force lunatik_opt_t)(1U << 2))) /* kprobes */
#define LUNATIK_OPT_MONITOR	((__force lunatik_opt_t)(1U << 3))
#define LUNATIK_OPT_SINGLE	((__force lunatik_opt_t)(1U << 4))
#define LUNATIK_OPT_EXTERNAL	((__force lunatik_opt_t)(1U << 5))
#define LUNATIK_OPT_PERCPU	((__force lunatik_opt_t)(1U << 6))
#define LUNATIK_OPT_NONE	((__force lunatik_opt_t)0)

#define lunatik_isirq(opt)		((opt) & LUNATIK_OPT_IRQ)
#define lunatik_ishardirq(opt)		((opt) & ((__force lunatik_opt_t)(1U << 2)))
#define lunatik_ismonitor(opt)		((opt) & LUNATIK_OPT_MONITOR)
#define lunatik_issingle(opt)		((opt) & LUNATIK_OPT_SINGLE)
#define lunatik_isexternal(opt)		((opt) & LUNATIK_OPT_EXTERNAL)
#define lunatik_ispercpu(opt)		((opt) & LUNATIK_OPT_PERCPU)
#define lunatik_iskthread()		(current->flags & PF_KTHREAD)
#define lunatik_isatomic()		(irq_count() || irqs_disabled())

#define lunatik_toruntime(L)	(*(lunatik_object_t **)lua_getextraspace(L))

#define lunatik_cannotsleep(L, s)	((s) && lunatik_isirq(lunatik_toruntime(L)->opt))

#define lunatik_getstate(runtime)	((lua_State *)(runtime)->private)
#define lunatik_isready(runtime)	\
	((runtime)->private && READ_ONCE(lunatik_runtimeof(runtime)->ready))
#define lunatik_isclosing(runtime)	(!(runtime)->private || !kref_read(&(runtime)->kref))

#define lunatik_handle(runtime, handler, ret, ...)	\
do {							\
	lua_State *L = lunatik_getstate(runtime);	\
	int n = lua_gettop(L);				\
	ret = handler(L, ## __VA_ARGS__);		\
	lua_settop(L, n);				\
} while (0)

#define lunatik_run(object, handler, ret, ...)					\
do {										\
	lunatik_object_t *_object = (object);					\
	lunatik_object_t *_runtime = lunatik_pin(_object);			\
	ret = -ENXIO;								\
	if (likely(_runtime != NULL)) {						\
		if (unlikely(lunatik_isowner(_runtime)))			\
			ret = -EDEADLK; /* a dispatch from under the lock it would take */	\
		else {								\
			lunatik_lock(_runtime);					\
			if (likely(lunatik_isready(_runtime))) {		\
				lunatik_cstack(_runtime) = current_stack_pointer;	\
				lunatik_handle(_runtime, handler, ret, ## __VA_ARGS__);	\
				lunatik_cstack(_runtime) = 0;			\
			}							\
			lunatik_unlock(_runtime);				\
		}								\
	}									\
	lunatik_unpin(_object);							\
} while(0)

#define lunatik_registering(registrant, call)	\
do {						\
	WRITE_ONCE(registrant, current);	\
	call;					\
	WRITE_ONCE(registrant, NULL);		\
} while (0)

#define lunatik_isregistrant(registrant)	(in_task() && READ_ONCE(registrant) == current)

#define lunatik_runcallback(registrant, runtime, handler, ret, ...)		\
do {										\
	if (lunatik_isregistrant(registrant)) /* the body runs on this task, unlocked */	\
		lunatik_handle(runtime, handler, ret, ## __VA_ARGS__);		\
	else									\
		lunatik_run(runtime, handler, ret, ## __VA_ARGS__);		\
} while (0)

typedef void (*lunatik_release_t)(void *);

typedef struct lunatik_defer_s lunatik_defer_t;
typedef void (*lunatik_finalize_t)(lunatik_defer_t *defer);

struct lunatik_defer_s {
	struct llist_node node;
	lunatik_finalize_t finalize;
};

typedef struct lunatik_class_s {
	const char *name;
	const luaL_Reg *methods;
	lunatik_release_t release;
	lunatik_opt_t opt;
	struct module *owner;
} lunatik_class_t;

typedef struct lunatik_object_s {
	struct kref kref;
	const lunatik_class_t *class;
	void *private;
	union {
		struct mutex mutex;
		spinlock_t spin;
	};
	struct task_struct *owner;
	lunatik_opt_t opt;
	gfp_t gfp;
	unsigned long flags;
	struct rcu_head rcu;
	union {
		lunatik_defer_t defer;
		struct work_struct work;
	};
} lunatik_object_t;

typedef struct lunatik_runtime_s {
	lunatik_object_t object;
	lunatik_object_t *percpu;
	int cpu;
	bool ready;
	unsigned long cstack;
	int errno;
} lunatik_runtime_t;

#define lunatik_runtimeof(runtime)	container_of(runtime, lunatik_runtime_t, object)
#define lunatik_cstack(runtime)		(lunatik_runtimeof(runtime)->cstack)

extern lunatik_object_t __rcu *lunatik_env;
extern struct task_struct *lunatik_rtnl;
DECLARE_PER_CPU(unsigned int, lunatik_runqueue);
extern const lunatik_class_t lunatik_runtime_class;

/* internals the C API depends on: the core's own, which doc/capi.md leaves out */
#define LUNATIK_ALLOC(L, a, u)	void *u = NULL; lua_Alloc a = lua_getallocf(L, &u)
#define lunatik_context(opt)	((opt) & (LUNATIK_OPT_SOFTIRQ | LUNATIK_OPT_HARDIRQ))
#define lunatik_monitormt(class, monitor)	((monitor) ? (const void *)&(class)->opt : (const void *)(class))
#define lunatik_argchecknull(L, o, i)	luaL_argcheck((L), (o) != NULL, (i), LUNATIK_ERR_CLOSED)

void lunatik_releaseobject(struct kref *kref);
void lunatik_monitorobject(lua_State *L, const lunatik_class_t *class);

static inline bool lunatik_hasindex(lua_State *L, int index)
{
	bool hasindex = lua_getfield(L, index, "__index") != LUA_TNIL;
	lua_pop(L, 1);
	return hasindex;
}

static inline void lunatik_newclass(lua_State *L, const lunatik_class_t *class, bool monitored)
{
	lua_newtable(L); /* mt = {} */
	luaL_setfuncs(L, class->methods, 0);
	lua_pushstring(L, class->name);
	lua_setfield(L, -2, "__name"); /* names the class in type errors and tostring */
	if (monitored)
		lunatik_monitorobject(L, class);
	if (!lunatik_hasindex(L, -1)) {
		lua_pushvalue(L, -1);  /* push mt */
		lua_setfield(L, -2, "__index");  /* mt.__index = mt */
	}
	lua_rawsetp(L, LUA_REGISTRYINDEX, lunatik_monitormt(class, monitored)); /* registry[key] = mt */
}

static inline bool lunatik_hasclass(lua_State *L, const lunatik_class_t *class)
{
	int type = lua_rawgetp(L, LUA_REGISTRYINDEX, lunatik_monitormt(class, false));
	lua_pop(L, 1); /* mt or nil */
	return type != LUA_TNIL;
}

static inline lunatik_class_t *lunatik_getclass(lua_State *L, int ix)
{
	lunatik_class_t *class = NULL;

	if (lua_type(L, ix) == LUA_TUSERDATA) {
		lua_getiuservalue(L, ix, 1); /* pushes nil when the userdata has no such value */
		class = (lunatik_class_t *)lua_touserdata(L, -1);
		lua_pop(L, 1); /* class */
	}
	return class;
}

static inline bool lunatik_isobject(lua_State *L, int ix, lunatik_object_t *object)
{
	lunatik_class_t *class = lunatik_getclass(L, ix);
	return class && object && object->class == class;
}

static inline lunatik_object_t **lunatik_testobject(lua_State *L, int ix)
{
	lunatik_object_t **pobject = (lunatik_object_t **)lua_touserdata(L, ix);
	return (pobject && lunatik_isobject(L, ix, *pobject)) ? pobject : NULL;
}

static inline lunatik_object_t **lunatik_checkpobject(lua_State *L, int ix)
{
	lunatik_object_t **pobject = lunatik_testobject(L, ix);
	luaL_argcheck(L, pobject != NULL, ix, "invalid object");
	return pobject;
}

#define LUNATIK_CHECKER(checker, T, argcheckclass, ...)		\
static inline T checker(lua_State *L, int ix)			\
{								\
	lunatik_object_t *object = lunatik_checkobject(L, ix);	\
	argcheckclass;						\
	T private = (T)object->private;				\
	lunatik_argchecknull(L, private, ix); /* closed */	\
	__VA_ARGS__						\
	return private;						\
}

static inline bool lunatik_isoneof(const lunatik_class_t *class, const lunatik_class_t *const *classes)
{
	for (; *classes != NULL; classes++)
		if (*classes == class)
			return true;
	return false;
}
/* end of internals */

#include "lunatik_lock.h"
#include "lunatik_fs.h"

int lunatik_runtime(lunatik_object_t **pruntime, const char *script, lunatik_opt_t opt);
int lunatik_stop(lunatik_object_t *runtime);
int lunatik_copyobjects(lua_State *Lto, lua_State *Lfrom, int ixfrom, int nobjects);

static inline int lunatik_nop(lua_State *L)
{
	return 0;
}

static inline int lunatik_cpcall(lua_State *L, lua_CFunction f, void *ud)
{
	lua_pushcfunction(L, f);
	lua_pushlightuserdata(L, ud);
	return lua_pcall(L, 1, 0, 0);
}

static inline const char *lunatik_pushexternalstring(lua_State *L, char *s, size_t len)
{
	LUNATIK_ALLOC(L, alloc, ud);
	s[len] = '\0';
	return lua_pushexternalstring(L, s, len, alloc, ud);
}

#define lunatik_pushoptinteger(L, cond, val)	((cond) ? lua_pushinteger((L), (val)) : lua_pushnil((L)))

static inline void *lunatik_realloc(lua_State *L, void *ptr, size_t osize, size_t nsize)
{
	LUNATIK_ALLOC(L, alloc, ud);
	return alloc(ud, ptr, osize, nsize);
}

#define lunatik_malloc(L, s)	lunatik_realloc((L), NULL, LUA_TNONE, (s))
void lunatik_free(const void *ptr);
#if LINUX_VERSION_CODE >= KERNEL_VERSION(7, 0, 0)
#define lunatik_blocksize(s)	max_t(size_t, (s), sizeof(lunatik_defer_t))
#else
#define lunatik_blocksize(s)	(s)	/* lunatik_free defers a vmalloc'd block alone, which is past a page */
#endif
#define lunatik_gfp(runtime)	((runtime)->gfp)

#define lunatik_enomem(L)	luaL_error((L), "not enough memory")

static inline void *lunatik_checknull(lua_State *L, void *ptr)
{
	if (ptr == NULL)
		lunatik_enomem(L);
	return ptr;
}

#define lunatik_checkalloc(L, s)	(lunatik_checknull((L), lunatik_malloc((L), (s))))
#define lunatik_checkzalloc(L, s)	(memset(lunatik_checkalloc((L), (s)), 0, (s)))

void lunatik_pusherrname(lua_State *L, int err);

static inline void lunatik_throw(lua_State *L, int ret)
{
	lunatik_pusherrname(L, ret);
	lua_error(L);
}

static inline int lunatik_unsupported(lua_State *L)
{
	lunatik_throw(L, -EOPNOTSUPP);
	return 0;
}

static inline int lunatik_pushfail(lua_State *L, int ret)
{
	lua_pushnil(L);
	lunatik_pusherrname(L, ret);
	return 2;
}

#define lunatik_tryret(L, ret, op, ...)		\
do {						\
	if ((ret = op(__VA_ARGS__)) < 0)	\
		lunatik_throw(L, ret);		\
} while (0)

#define lunatik_try(L, op, ...)				\
do {							\
	int ret;					\
	lunatik_tryret(L, ret, op, __VA_ARGS__);	\
} while (0)

static inline const char *lunatik_errmsg(lua_State *L)
{
	return lua_type(L, -1) == LUA_TSTRING ? lua_tostring(L, -1) : "error object is not a string";
}

static inline int lunatik_catch(lua_State *L, lua_CFunction f, void *ud, const char *name)
{
	if (lunatik_cpcall(L, f, ud) != LUA_OK) {
		pr_err_ratelimited("%s: %s\n", lunatik_errmsg(L), name);
		return -ECANCELED;
	}
	return 0;
}

#define lunatik_isinternalerrno(e)	((e) <= -ERESTARTSYS && (e) >= -ENOGRACE)
#define lunatik_iserrno(e)		((e) <= 0 && (e) >= -MAX_ERRNO && !lunatik_isinternalerrno(e))

static inline int lunatik_opterrno(lua_State *L, int ix)
{
	lua_Integer err = lua_tointeger(L, ix);

	if (!lua_isnoneornil(L, ix) && (lua_type(L, ix) != LUA_TNUMBER || !lunatik_iserrno(err)))
		luaL_error(L, "invalid errno");
	return (int)err;
}

static inline bool lunatik_optfield(lua_State *L, int idx, const char *field, int type)
{
	int _type = lua_getfield(L, idx, field);
	if (_type != type && _type != LUA_TNIL)
		luaL_error(L, "bad field '%s' (%s expected, got %s)", field,
			lua_typename(L, type), lua_typename(L, _type));
	return _type == type;
}

static inline void lunatik_checkfield(lua_State *L, int idx, const char *field, int type)
{
	if (!lunatik_optfield(L, idx, field, type))
		luaL_error(L, "bad field '%s' (%s expected, got nil)", field, lua_typename(L, type));
}

static inline const char *lunatik_checkname(lua_State *L, int ix, size_t maxlen)
{
	lunatik_checkfield(L, ix, "name", LUA_TSTRING);
	const char *name = lua_tostring(L, -1);

	if (name[0] == '\0') /* the kernel WARNs on an empty name */
		luaL_error(L, "bad field 'name' (empty)");
	if (strlen(name) != lua_rawlen(L, -1)) /* the kernel would take only what precedes the NUL */
		luaL_error(L, "bad field 'name' (contains zeros)");
	if (strlen(name) > maxlen)
		luaL_error(L, "'name' is too long");
	return name;
}

static inline lua_Integer lunatik_checkfieldinteger(lua_State *L, const char *field, lua_Integer min, lua_Integer max)
{
	lua_Integer v = lua_tointeger(L, -1);
	if (v < min || v > max)
		luaL_error(L, "bad field '%s' (out of bounds)", field);
	return v;
}

#define LUNATIK_ERR_CLOSED	"closed object"
#define LUNATIK_ERR_SINGLE	"cannot share SINGLE object"
#define LUNATIK_ERR_METATABLE	"metatable not found"
#define LUNATIK_ERR_CONTEXT	"process-context class in interrupt-context runtime"
#define LUNATIK_ERR_RUNTIME	"runtime context mismatch"
#define LUNATIK_ERR_ARMED	"not allowed once the runtime is armed"
#define LUNATIK_ERR_UNARMED	"not allowed before the runtime is armed"
#define LUNATIK_ERR_RTNL	"not allowed under RTNL"
#define LUNATIK_ERR_OWNER	"not allowed from the runtime itself"
#define LUNATIK_ERR_CLOSING	"not allowed while the runtime closes"
#define LUNATIK_ERR_IRQS	"not allowed with IRQs disabled"
#define LUNATIK_ERR_HARDIRQ	"not allowed in a hardirq runtime"
#define LUNATIK_ERR_REPLAY	"not allowed inside a replay"
#define LUNATIK_ERR_RUNQUEUE	"not allowed under the runqueue lock"

static inline void lunatik_checkclosing(lua_State *L)
{
	if (lunatik_isclosing(lunatik_toruntime(L)))
		luaL_error(L, LUNATIK_ERR_CLOSING);
}

static inline void lunatik_checkcontext(lua_State *L, const char *name, lunatik_opt_t opt)
{
	if (lunatik_context(lunatik_toruntime(L)->opt) != lunatik_context(opt))
		luaL_error(L, LUNATIK_ERR_RUNTIME ": %s needs %s", name,
			lunatik_ishardirq(opt) ? "hardirq" : lunatik_isirq(opt) ? "softirq" : "process");
}

static inline lunatik_object_t *lunatik_checkruntime(lua_State *L, const char *name, lunatik_opt_t opt)
{
	lunatik_checkcontext(L, name, opt);
	lunatik_checkclosing(L);
	return lunatik_toruntime(L);
}

static inline lunatik_opt_t lunatik_optcontext(lua_State *L, int ix)
{
	static const char *const contexts[] = {"process", "softirq", "hardirq", NULL};
	static const lunatik_opt_t opts[] = {LUNATIK_OPT_NONE, LUNATIK_OPT_SOFTIRQ, LUNATIK_OPT_HARDIRQ};

	return opts[luaL_checkoption(L, ix, "process", contexts)];
}

static inline void lunatik_checkclass(lua_State *L, const lunatik_class_t *class)
{
	if (lunatik_cannotsleep(L, !lunatik_isirq(class->opt)))
		luaL_error(L, "'%s': %s", class->name, LUNATIK_ERR_CONTEXT);
}

#define lunatik_setrtnl(task)	WRITE_ONCE(lunatik_rtnl, (task))
#define lunatik_isrtnl()	(READ_ONCE(lunatik_rtnl) == current)

#define lunatik_isrunqueue()	unlikely(this_cpu_read(lunatik_runqueue) != 0)
#define lunatik_maskgfp(gfp)	(lunatik_isrunqueue() ? ((gfp) & ~__GFP_KSWAPD_RECLAIM) | __GFP_NOWARN : (gfp))

#define lunatik_setrunqueue(flags)	\
do {					\
	local_irq_save(flags);		\
	this_cpu_inc(lunatik_runqueue);	\
} while (0)

#define lunatik_unsetrunqueue(flags)	\
do {					\
	this_cpu_dec(lunatik_runqueue);	\
	local_irq_restore(flags);	\
} while (0)

static inline void lunatik_checkrtnl(lua_State *L)
{
	if (lunatik_isrtnl())
		luaL_error(L, LUNATIK_ERR_RTNL);
}

static inline void lunatik_checkrunqueue(lua_State *L)
{
	if (lunatik_isrunqueue())
		luaL_error(L, LUNATIK_ERR_RUNQUEUE);
}

static inline void lunatik_checkarmed(lua_State *L)
{
	lunatik_checkrtnl(L);
	if (unlikely(lunatik_cannotsleep(L, lunatik_isready(lunatik_toruntime(L)))))
		luaL_error(L, LUNATIK_ERR_ARMED);
}

static inline void lunatik_checkowner(lua_State *L, lunatik_object_t *runtime)
{
	if (lunatik_isowner(runtime))
		luaL_error(L, LUNATIK_ERR_OWNER);
}

static inline void lunatik_checkirqs(lua_State *L)
{
	if (irqs_disabled())
		luaL_error(L, LUNATIK_ERR_IRQS);
}

static inline void lunatik_checkhardirq(lua_State *L)
{
	if (lunatik_ishardirq(lunatik_toruntime(L)->opt))
		luaL_error(L, LUNATIK_ERR_HARDIRQ);
}

lunatik_object_t *lunatik_newobject(lua_State *L, const lunatik_class_t *class, size_t size, lunatik_opt_t opt);
lunatik_object_t *lunatik_createobject(const lunatik_class_t *class, size_t size, lunatik_opt_t opt);
void lunatik_cloneobject(lua_State *L, lunatik_object_t *object);
void lunatik_closeprivate(lunatik_object_t *object);
int lunatik_closeobject(lua_State *L);
int lunatik_deleteobject(lua_State *L);

#define lunatik_argcheckclass(L, ix, object, cls)	\
	luaL_argexpected((L), (object)->class == (cls), (ix), (cls)->name)

#define lunatik_checkobject(L, i)	(*lunatik_checkpobject((L), (i)))
#define lunatik_toobject(L, i)		(*(lunatik_object_t **)lua_touserdata((L), (i)))
#define lunatik_getobject(o)		kref_get(&(o)->kref)
#define lunatik_putobject(o)		kref_put(&(o)->kref, lunatik_releaseobject)
bool lunatik_trygetobject(lunatik_object_t *object);

static inline void lunatik_pushobject(lua_State *L, lunatik_object_t *object)
{
	lunatik_cloneobject(L, object);
	lunatik_getobject(object);
}

static inline lunatik_object_t *lunatik_checkshareable(lua_State *L, int ix)
{
	lunatik_object_t *object = lunatik_checkobject(L, ix);

	if (lunatik_issingle(object->opt))
		luaL_argerror(L, ix, LUNATIK_ERR_SINGLE);
	return object;
}

static inline int lunatik_checkobjects(lua_State *L, int ixfrom)
{
	int top = lua_gettop(L);
	int ix;

	for (ix = ixfrom; ix <= top; ix++)
		lunatik_checkshareable(L, ix);
	return max(top - ixfrom + 1, 0);
}

static inline lunatik_object_t *lunatik_checkobjectclass(lua_State *L, int ix, const lunatik_class_t *cls)
{
	lunatik_object_t *object = lunatik_checkobject(L, ix);
	lunatik_argcheckclass(L, ix, object, cls);
	return object;
}

#define LUNATIK_CLASSES(name, ...)	\
static const lunatik_class_t *lua##name##_classes[] = { __VA_ARGS__, NULL }

static inline void lunatik_require(lua_State *L, const lunatik_class_t *class)
{
	if (lunatik_hasclass(L, class))
		return;
	if (lunatik_ismonitor(class->opt))
		lunatik_newclass(L, class, true);
	lunatik_newclass(L, class, false);
}

static inline void lunatik_newclasses(lua_State *L, const lunatik_class_t **classes)
{
	for (; *classes; classes++)
		lunatik_require(L, *classes);
}

#define LUNATIK_OPENER(libname)		int luaopen_##libname(lua_State *L)

#define LUNATIK_NEWLIB(libname, funcs, classes)					\
int luaopen_##libname(lua_State *L);						\
int luaopen_##libname(lua_State *L)						\
{										\
	const lunatik_class_t **clss = classes; /* avoid -Waddress */		\
	luaL_newlib(L, funcs);							\
	if (clss)								\
		lunatik_newclasses(L, clss);					\
	return 1;								\
}										\
EXPORT_SYMBOL_GPL(luaopen_##libname)

#define LUNATIK_PRIVATECHECKER(checker, T, cls, ...)	\
	LUNATIK_CHECKER(checker, T, lunatik_argcheckclass(L, ix, object, cls), ##__VA_ARGS__)

#define LUNATIK_PRIVATECHECKERS(checker, T, tname, ...)						\
static const lunatik_class_t *const checker##_classes[] = { __VA_ARGS__, NULL };		\
LUNATIK_CHECKER(checker, T, luaL_argexpected(L, lunatik_isoneof(object->class, checker##_classes), ix, tname))

#define LUNATIK_INTEGERGETTER(name, checker, expr)	\
static int name(lua_State *L)				\
{							\
	__auto_type private = checker(L, 1);		\
	lua_pushinteger(L, expr);			\
	return 1;					\
}

#define lunatik_getregistry(L, key)	lua_rawgetp((L), LUA_REGISTRYINDEX, (key))

static inline lunatik_object_t *lunatik_getregistryobject(lua_State *L, const void *key)
{
	lunatik_object_t **pobject = lunatik_getregistry(L, key) == LUA_TUSERDATA ? lunatik_testobject(L, -1) : NULL;
	return pobject != NULL ? *pobject : NULL;
}

#define lunatik_setstring(L, idx, hook, field, maxlen)		\
do {								\
	size_t len;						\
	lunatik_checkfield(L, idx, #field, LUA_TSTRING);	\
	const char *str = lua_tolstring(L, -1, &len);		\
	if (len >= maxlen)					\
		luaL_error(L, "'%s' is too long", #field);	\
	strscpy_pad((char *)hook->field, str, maxlen);		\
	lua_pop(L, 1);						\
} while (0)

#define lunatik_setinteger(L, idx, hook, field, min, max) 		\
do {									\
	lunatik_checkfield(L, idx, #field, LUA_TNUMBER);		\
	hook->field = lunatik_checkfieldinteger(L, #field, min, max);	\
	lua_pop(L, 1);							\
} while (0)

#define lunatik_optinteger(L, idx, priv, field, min, max, opt)		\
do {									\
	priv->field = lunatik_optfield(L, idx, #field, LUA_TNUMBER) ?	\
		lunatik_checkfieldinteger(L, #field, min, max) : opt;	\
	lua_pop(L, 1);							\
} while (0)

static inline void lunatik_optcfunction(lua_State *L, int idx, const char *field, lua_CFunction default_func)
{
	if (lua_getfield(L, idx, field) != LUA_TFUNCTION) {
		lua_pop(L, 1);
		lua_pushcfunction(L, default_func);
	}
}

static inline void lunatik_checkcallbacks(lua_State *L, int idx, const char *const *fields)
{
	for (; *fields != NULL; fields++) {
		lunatik_optfield(L, idx, *fields, LUA_TFUNCTION);
		lua_pop(L, 1);
	}
}

#define lunatik_checkbounds(L, idx, val, min, max)	\
	luaL_argcheck(L, val >= min && val <= max, idx, "out of bounds")

static inline lua_Integer lunatik_checkinteger(lua_State *L, int idx, lua_Integer min, lua_Integer max)
{
	lua_Integer v = luaL_checkinteger(L, idx);
	lunatik_checkbounds(L, idx, v, min, max);
	return v;
}

static inline long lunatik_opttimeout(lua_State *L, int idx)
{
	return lua_isnoneornil(L, idx) ? MAX_SCHEDULE_TIMEOUT :
		(long)msecs_to_jiffies((unsigned int)lunatik_checkinteger(L, idx, 0, INT_MAX));
}

static inline void lunatik_register(lua_State *L, int ix, const void *key)
{
	lua_pushvalue(L, ix);
	lua_rawsetp(L, LUA_REGISTRYINDEX, key); /* pop value */
}

static inline void lunatik_unregister(lua_State *L, const void *key)
{
	lua_pushnil(L);
	lua_rawsetp(L, LUA_REGISTRYINDEX, key); /* pop nil */
}

static inline void lunatik_checkregister(lua_State *L, const void *key, int status)
{
	if (status != LUA_OK) {
		lunatik_unregister(L, key);
		lua_error(L);
	}
}

static inline void lunatik_tryregister(lua_State *L, const void *key, lua_CFunction f, void *ctx)
{
	lunatik_register(L, -1, key); /* may fail to allocate, the unregister cannot */
	lunatik_checkregister(L, key, lunatik_cpcall(L, f, ctx));
}

static inline int lunatik_sethandle(lua_State *L)
{
	/* stack: key, private, handle, value */
	lua_rawsetp(L, LUA_REGISTRYINDEX, lua_touserdata(L, 2)); /* pop value */
	lua_rawsetp(L, LUA_REGISTRYINDEX, lua_touserdata(L, 1)); /* pop handle */
	return 0;
}

static inline void lunatik_registerhandle(lua_State *L, int ix, const void *private, const void *key)
{
	ix = lua_absindex(L, ix);
	lua_pushcfunction(L, lunatik_sethandle);
	lua_pushlightuserdata(L, (void *)key);
	lua_pushlightuserdata(L, (void *)private);
	lua_pushvalue(L, -4); /* handle */
	lua_pushvalue(L, ix);
	if (lua_pcall(L, 4, 0, 0) != LUA_OK) {
		lunatik_unregister(L, private);
		lunatik_closeprivate(lunatik_toobject(L, -2)); /* a raise leaves the script no handle to stop */
		lua_error(L);
	}
}

#define lunatik_registerobject(L, ix, object)	lunatik_registerhandle((L), (ix), (object)->private, (object))

static inline void lunatik_unregisterobject(lua_State *L, lunatik_object_t *object)
{
	lunatik_unregister(L, object->private); /* remove private */
	lunatik_unregister(L, object); /* remove object, now it might be GC'ed */
}

static inline void lunatik_stopobject(lua_State *L, lunatik_object_t *object)
{
	if (object->private != NULL) {
		lunatik_unregisterobject(L, object);
		lunatik_closeprivate(object);
	}
}

#define lunatik_thrower(L, ret, undo, object)					\
do {										\
	undo((L), (object)); /* first: pushing the errno's name can raise */	\
	lunatik_throw((L), (ret));						\
} while (0)

static inline void lunatik_setflag(lua_State *L, const void *key, bool on)
{
	lua_pushboolean(L, on);
	lua_rawsetp(L, LUA_REGISTRYINDEX, key);
}

static inline bool lunatik_getflag(lua_State *L, const void *key)
{
	lunatik_getregistry(L, key);
	bool on = lua_toboolean(L, -1);

	lua_pop(L, 1);
	return on;
}

static inline void lunatik_seedflag(lua_State *L, const void *key)
{
	lunatik_setflag(L, key, lunatik_getflag(L, key));
}

#define lunatik_attach(L, obj, field, new_fn, ...)	\
do {							\
	lunatik_object_t *_object = new_fn((L), ##__VA_ARGS__);	\
	lunatik_register((L), -1, _object); /* a raise frees _object, which obj->field must not name */	\
	obj->field = _object;				\
	lua_pop((L), 1);				\
} while (0)

/* the script's body runs without the lock, before ready is set */
#define lunatik_ownsstate(runtime)	\
	(!READ_ONCE(lunatik_runtimeof(runtime)->ready) || lunatik_isowner(runtime))

#define lunatik_detach(runtime, obj, field)			\
do {								\
	lua_State *L = lunatik_getstate(runtime);		\
	/* might be called on lunatik_stop, or on a worker while a callback runs in the state */	\
	if (L != NULL && lunatik_ownsstate(runtime))		\
		lunatik_unregister(L, obj->field);		\
	obj->field = NULL;					\
} while (0)

#include "lunatik_val.h"
#include "lunatik_percpu.h"

#endif

