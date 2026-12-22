/*
* SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

/***
* Set of runtimes, one per CPU id, running the same script.
* @module lunatik
*/

#include <linux/percpu.h>

#include <lunatik.h>
#include "lunatik_core.h"

#define lunatik_foreachdata(percpu, i)	for (unsigned int i = 0; i < (percpu)->ndata; i++)

/***
* Set of runtimes, one per CPU id, running the same script. A callback dispatched
* through it reaches the runtime of the CPU it fired on.
* @type percpu
*/
static lunatik_object_t *lunatik_finddata(lunatik_percpu_t *percpu, const lunatik_class_t *class)
{
	lunatik_foreachdata(percpu, i)
		if (percpu->data[i]->class == class)
			return percpu->data[i];
	return NULL;
}

static lunatik_object_t *lunatik_newdata(lua_State *L, lunatik_object_t *object, const lunatik_class_t *class, size_t size)
{
	lunatik_percpu_t *percpu = lunatik_topercpu(object);
	size_t osize = percpu->ndata * sizeof(lunatik_object_t *);
	lunatik_object_t *data;

	percpu->data = lunatik_checknull(L, lunatik_realloc(L, percpu->data, osize, osize + sizeof(lunatik_object_t *)));
	if ((data = lunatik_createobject(class, size, LUNATIK_OPT_NONE)) == NULL)
		lunatik_enomem(L);
	lunatik_getobject(object); /* stop releases it; collection never sees data outstanding */
	percpu->data[percpu->ndata++] = data;
	return data;
}

lunatik_object_t *lunatik_percpudata(lua_State *L, const lunatik_class_t *class, size_t size)
{
	lunatik_object_t *object = lunatik_getpercpu(L);

	if (object == NULL)
		return NULL;

	if (lunatik_isready(lunatik_toruntime(L)))
		luaL_error(L, LUNATIK_ERR_ARMED);

	lunatik_object_t *data = lunatik_finddata(lunatik_topercpu(object), class);
	return data != NULL ? data : lunatik_newdata(L, object, class, size);
}
EXPORT_SYMBOL(lunatik_percpudata);

static void lunatik_stopdata(lunatik_object_t *object)
{
	lunatik_percpu_t *percpu = lunatik_topercpu(object);

	lunatik_foreachdata(percpu, i) {
		lunatik_closeprivate(percpu->data[i]); /* the class's release runs here, before the runtimes close */
		lunatik_putobject(percpu->data[i]);
		lunatik_putobject(object);
	}
	percpu->ndata = 0;
	lunatik_free(percpu->data);
	percpu->data = NULL;
}

#define lunatik_foreachruntime(percpu, cpu, runtime)	\
	for_each_possible_cpu(cpu)			\
		if ((runtime = *per_cpu_ptr((percpu)->runtimes, cpu)) != NULL)

static int lunatik_closeruntimes(lunatik_percpu_t *percpu)
{
	lunatik_object_t *runtime;
	int cpu, ret = 0;

	lunatik_foreachruntime(percpu, cpu, runtime)
		if ((ret = lunatik_closekillable(runtime)) != 0)
			break;
	return ret;
}

static void lunatik_releasepercpu(void *private)
{
	lunatik_percpu_t *percpu = (lunatik_percpu_t *)private;
	lunatik_object_t *runtime;
	int cpu;

	if (percpu->runtimes == NULL)
		return;

	lunatik_foreachruntime(percpu, cpu, runtime)
		lunatik_putobject(runtime);
	free_percpu(percpu->runtimes);
}

static int lunatik_resumeruntime(lua_State *L, lunatik_object_t *runtime, int nargs, char *error)
{
	int nresults = -ENXIO;

	lunatik_try(L, lunatik_lockkillable, runtime); /* dispatches once its script registers a hook */
	if (likely(lunatik_isready(runtime))) {
		lua_State *Lto = lunatik_getstate(runtime);

		nresults = lunatik_resume(Lto, L, 2, nargs);
		if (nresults < 0) /* the caller raises: a longjmp here would skip the unlock */
			strscpy(error, lunatik_errmsg(Lto), LUAL_BUFFERSIZE);
		lua_pop(Lto, nresults < 0 ? 1 : nresults); /* the message, or the yield a broadcast drops */
	}
	lunatik_unlock(runtime);
	return nresults;
}

static inline void lunatik_checkowners(lua_State *L, lunatik_percpu_t *percpu)
{
	lunatik_object_t *runtime;
	int cpu;

	lunatik_foreachruntime(percpu, cpu, runtime)
		lunatik_checkowner(L, runtime);
}

/***
* Resumes every runtime, as `runtime:resume` does, delivering the same objects to each.
* The first resume calls the function each runtime's script returned with them as its arguments,
* and each later one returns them from the `coroutine.yield()` it is suspended in. Nothing comes
* back: a broadcast has no single set of values to return, so what a runtime yields is dropped.
* @function resume
* @param ... objects passed to each runtime's function, or returned by its `coroutine.yield()`
* @raise "closed object" if the object has been stopped; otherwise the error of the
*   first runtime that refuses a value it cannot carry or raises on resumption, naming its CPU,
*   with the runtimes after it not resumed. A runtime that refuses a value stays where it yielded;
*   one that raises is dead, so every later resume delivers to the CPUs before it again and fails
*   on it again; "not allowed from the runtime itself" from under the lock of one of the set's
*   runtimes, the contexts @{percpu:stop|stop} names, where its resumption would wait on that lock;
*   "EINTR" if the stop of the calling kernel thread, or a fatal signal to any other task,
*   ends its wait for the lock of one of the set's runtimes, the runtimes after it not resumed
*/
static int lunatik_resumepercpu(lua_State *L)
{
	lunatik_object_t *object = lunatik_checkobjectclass(L, 1, &lunatik_percpu_class);
	lunatik_percpu_t *percpu = lunatik_topercpu(object);
	int nargs = lua_gettop(L) - 1;
	char error[LUAL_BUFFERSIZE];
	lunatik_object_t *runtime;
	int cpu;

	lunatik_checkowners(L, percpu);
	lunatik_foreachruntime(percpu, cpu, runtime) {
		int status = lunatik_resumeruntime(L, runtime, nargs, error);

		luaL_argcheck(L, status != -ENXIO, 1, LUNATIK_ERR_CLOSED);
		if (status < 0)
			luaL_error(L, "cpu %d: %s", cpu, error);
	}
	return 0;
}

/***
* Closes the objects the runtimes share, then every runtime, releasing their Lua states.
* @function stop
* @raise "not allowed from the runtime itself" from a callback or a resumed body of one of the
*   set's runtimes, where its close would wait on the lock that task holds;
*   "EINTR" if the stop of the calling kernel thread, or a fatal signal to any other task,
*   ends its wait for the lock of one of the set's runtimes, the runtimes before it closed
*/
static int lunatik_stoppercpu(lua_State *L)
{
	lunatik_object_t *object = lunatik_checkobjectclass(L, 1, &lunatik_percpu_class);

	lunatik_checkowners(L, lunatik_topercpu(object));
	lunatik_stopdata(object);
	lunatik_try(L, lunatik_closeruntimes, lunatik_topercpu(object));
	return 0;
}

static const luaL_Reg lunatik_percpu_mt[] = {
	{"__gc", lunatik_deleteobject},
	{"__close", lunatik_stoppercpu},
	{"stop", lunatik_stoppercpu},
	{"resume", lunatik_resumepercpu},
	{NULL, NULL}
};

const lunatik_class_t lunatik_percpu_class = {
	.name = "lunatik.percpu",
	.methods = lunatik_percpu_mt,
	.release = lunatik_releasepercpu,
	.opt = LUNATIK_OPT_PERCPU,
	.owner = THIS_MODULE,
};

/***
* Creates one runtime per CPU id, each loading the given script in the calling context.
* The runtimes are dispatched by CPU: see `lunatik.cpu` and `runner.run`.
* They close on `stop()`, when a to-be-closed variable holding the set goes out of scope, or when
* the last reference to the set is dropped. A hook its script registers with the kernel is one
* the runtimes share, and it holds the set until `stop()`, so dropping the handle does not close a
* set whose script registered one, and `stop()` cannot be called once its last handle is gone. A
* script stops the sets it creates, as it stops a runtime: see @{runtime|lunatik.runtime}. Only a
* process runtime's `lunatik` module has it.
* @function percpu
* @tparam string script script name (e.g., `"mymod"` loads `/lib/modules/lua/mymod.lua`)
* @tparam[opt="process"] string context execution context, as in @{runtime|lunatik.runtime}
* @param ... Lunatik objects the body of each runtime receives as its arguments, as in
*   @{runtime|lunatik.runtime}
* @treturn percpu
* @raise if allocation fails, the script errors on load or an object cannot cross, as in
*   @{runtime|lunatik.runtime}, after releasing the runtimes already created
* @within lunatik
*/
int lunatik_percpu(lua_State *L)
{
	const char *script = luaL_checkstring(L, 1);
	lunatik_opt_t opt = lunatik_optcontext(L, 2);
	int nobjects = lunatik_checkobjects(L, LUNATIK_OBJECTIX);
	int cpu;

	lunatik_object_t *object = lunatik_newobject(L, &lunatik_percpu_class, sizeof(lunatik_percpu_t), opt);
	lunatik_percpu_t *percpu = lunatik_topercpu(object);

	if ((percpu->runtimes = alloc_percpu(lunatik_object_t *)) == NULL)
		lunatik_enomem(L);

	for_each_possible_cpu(cpu) {
		if (lunatik_newruntime(per_cpu_ptr(percpu->runtimes, cpu), L, script, opt, object, cpu, nobjects) != 0) {
			lunatik_stopdata(object);
			lunatik_closeprivate(object); /* release the runtimes now, not on collection */
			lua_error(L);
		}
	}
	return 1;
}

