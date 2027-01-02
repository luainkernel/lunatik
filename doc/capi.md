# Lunatik C API

```C
#include <lunatik.h>
```

This page is the C API of Lunatik: what it documents is what a binding may use, and a minor release
only adds to it. A `lunatik_` or `LUNATIK_` name `lunatik.h`, or a header it includes, defines and
this page leaves out is the core's own, which the API's inline functions and macros are built on
and any release may change; those `lunatik.h` defines itself sit in a section of their own. The
headers under `lib/` follow the core's, a section each, from [luacrypto](#luacrypto); they belong
to the bindings beside them, and any release may change them. A binding uses the
[Lua C API](https://www.lua.org/manual/5.5/manual.html#4) besides, and builds as
[Building out of tree](#building-out-of-tree) says.

## Types

### lunatik\_class\_t
```C
typedef void (*lunatik_release_t)(void *);

typedef struct lunatik_class_s {
	const char        *name;
	const luaL_Reg    *methods;
	lunatik_release_t  release;
	lunatik_opt_t      opt;
	struct module     *owner;
} lunatik_class_t;
```
Describes a Lunatik object class.

- `name`: the class's type name, quoted by type errors and `__name`.
- `methods`: `NULL`-terminated array of Lua methods registered in the metatable. It carries
  `{"__gc", lunatik_deleteobject}`, which drops the reference the userdata holds: without it, the
  object and its private are never released. `{"__close", lunatik_closeobject}` and
  `{"close", lunatik_closeobject}` release the private before the collector does, through
  [`lunatik_closeprivate`](#lunatik_closeprivate).
- `release`: called once with the private, at the first of
  [`lunatik_closeprivate`](#lunatik_closeprivate), which an object's `close` or `stop` and
  `lunatik_stop` run, and the drop of the last reference; Lunatik then frees the private, unless
  the class is `LUNATIK_OPT_EXTERNAL`. It runs on the task that closed the object or dropped that
  reference, or, when that drop runs in atomic context, on a kernel worker, so a release may sleep.
  May be `NULL`.
- `opt`: bitmask of `LUNATIK_OPT_*` flags controlling class behaviour. Flags are inherited by
  every instance via `object->opt = opt | class->opt` (see `lunatik_newobject`). Flags differ
  in whether they act as **constraints** or **capabilities**:
  - `LUNATIK_OPT_SOFTIRQ` *(constraint)*: all instances use `GFP_ATOMIC` and a spinlock:
    `spin_lock_bh`, or `spin_lock_irqsave` when interrupts are already off; absence means mutex and
    `GFP_KERNEL`. Use for classes whose handlers fire in softirq context (netfilter, XDP). Because
    this flag is always inherited, a SOFTIRQ class can never produce a non-SOFTIRQ instance.
  - `LUNATIK_OPT_HARDIRQ` *(constraint)*: like `SOFTIRQ`, but always `spin_lock_irqsave`, whatever
    the interrupt state. Required for classes whose handlers can fire inside an interrupt handler or
    with interrupts off (e.g. kprobes): an interrupt on the CPU that holds a lock taken with
    interrupts on would spin on it forever.
  - `LUNATIK_OPT_MONITOR` *(capability)*: the class supports a monitored metatable that wraps Lua
    method calls with the object lock, enabling safe concurrent access from multiple runtimes.
    Inherited by default but cancelled when an instance is created with `LUNATIK_OPT_SINGLE`. A
    metamethod other than `__tostring`, which reads the object as a method does, and a method
    named `close` or `stop` are left unwrapped: a close or a stop takes the lock itself, as
    `lunatik_closeprivate` does, and would wait on the one the wrapper holds. The wrapper waits for
    the lock with
    `lunatik_lockkillable`: the stop of a kernel thread, or a fatal signal to any other task, ends
    the wait and the call raises `EINTR`. While the method runs, the calling runtime allocates with
    the object's `gfp` and its collector is stopped, so no finalizer runs under the lock. Once the
    lock is released and the runtime's `gfp` restored, the wrapper restarts the collector only if it
    was running, and takes one collector step when the heap the collector counts holds more
    kilobytes than before the method, whether it returned or raised. So a loop whose allocations all
    happen inside monitored methods still collects. A collector the script stopped takes no step, and
    a method that allocated nothing costs none. A call or return hook the
    calling thread set with `debug.sethook` is cleared for the method and restored after it, so no
    hook runs under the lock either: the hook sees the wrapper's call and return, not the method's.
    A line or count hook, which a method written in C never fires, stays set. An argument error the
    method raises, with `luaL_argerror` or a check built on it, reaches the script as it would from
    a method that is not wrapped: with the method's name, the script's line and, in a call written
    with a colon, self left out of the count. Any other error reaches it as the method raised it,
    a `luaL_error` message without the script's line.
  - `LUNATIK_OPT_SINGLE` *(constraint)*: all instances are private and non-shareable by default.
    Like `SOFTIRQ`, this is always inherited and cannot be overridden per instance.
  - `LUNATIK_OPT_EXTERNAL` *(constraint)*: `object->private` holds an external pointer — Lunatik
    will not free it on release.
  - `LUNATIK_OPT_IRQ`: the bit both `SOFTIRQ` and `HARDIRQ` carry, which `lunatik_isirq(opt)`
    tests; it is not set alone.
  - `LUNATIK_OPT_PERCPU`: marks the `percpu` class, whose private holds one runtime per CPU;
    internal to the core.
  - `LUNATIK_OPT_NONE`: `0`, no flag.
- `owner`: the module the class's methods and `release` live in, `THIS_MODULE`, as a
  `struct file_operations` names its own; a class that leaves it `NULL`, as `THIS_MODULE` is in a
  built-in build, holds nothing. Every object of the class holds a reference to it from
  its creation to its release, so the module stays loaded while an object is left, in an
  `rcu.table` such as `_ENV` or in a runtime that never required its library. A state that
  [`lunatik_cloneobject`](#lunatik_cloneobject) creates the class's metatables in holds another
  until it closes.

### lunatik\_object\_t
```C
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
```
A Lunatik object. A binding reads `class`, `private` and `opt`, and `gfp` through
[`lunatik_gfp`](#lunatik_gfp); the other fields are the core's.

- `kref`: the count of the object's references, `1` at its creation, taken and dropped through
  [`lunatik_getobject`](#lunatik_getobject), [`lunatik_trygetobject`](#lunatik_trygetobject) and
  [`lunatik_putobject`](#lunatik_putobject), whose drop to zero runs the release. It changes
  atomically, under no lock.
- `class`: the class the object was created with, set at its creation and never changed.
- `private`: the data of the class. [`lunatik_newobject`](#lunatik_newobject) and
  [`lunatik_createobject`](#lunatik_createobject) allocate it zeroed, and the binding sets it for a
  `LUNATIK_OPT_EXTERNAL` class. [`lunatik_closeprivate`](#lunatik_closeprivate) clears it under the
  object's lock, so `NULL` is a closed object, and a method the monitor does not wrap, a `close` or the
  runtime's `stop`, reads it under that lock.
- `mutex` and `spin`: the object's lock, a mutex for a process-context object and a spinlock for a
  `LUNATIK_OPT_SOFTIRQ` or `LUNATIK_OPT_HARDIRQ` one, taken through [`lunatik_lock`](#lunatik_lock),
  set up at the object's creation and torn down at its release.
- `owner`: the task that holds the lock, `NULL` while none does. [`lunatik_lock`](#lunatik_lock)
  writes it once it holds the lock and `lunatik_unlock` clears it before letting go;
  [`lunatik_isowner`](#lunatik_isowner) reads it without the lock, since only the holder writes it.
- `opt`: the `LUNATIK_OPT_*` flags of the object, its class's and those it was created with, as
  [`lunatik_newobject`](#lunatik_newobject) computes them, set at its creation and never changed.
- `gfp`: the flags the object allocates with, `GFP_ATOMIC` for a `LUNATIK_OPT_SOFTIRQ` or
  `LUNATIK_OPT_HARDIRQ` object and `GFP_KERNEL` otherwise, set at its creation. A runtime's changes
  as [`lunatik_gfp`](#lunatik_gfp) says, written by the code that runs in it.
- `flags`: the interrupt state `spin_lock_irqsave` saves, which `lunatik_lock` writes once it holds
  the lock and `lunatik_unlock` restores.
- `rcu`: the head the release frees the object through, after a grace period, so a reader that
  found it under `rcu_read_lock()` can still read its count.
- `defer` and `work`: the item and the work the release runs on a kernel worker through, when the
  last reference drops in atomic context, as [`lunatik_putobject`](#lunatik_putobject) says; they
  share their memory, since the item is done with before the work is set up.

### lunatik\_opt\_t
```C
typedef u8 __bitwise lunatik_opt_t;
```
The type of the `LUNATIK_OPT_*` flags, of a class's `opt` and of an object's. It is `__bitwise`, so
sparse (`make C=1`) warns on a plain integer mixed into it: flags combine with `|`, and a cast
into the type carries `__force`, as the `LUNATIK_OPT_*` definitions do.

### lunatik\_isirq
```C
bool lunatik_isirq(lunatik_opt_t opt);
bool lunatik_ishardirq(lunatik_opt_t opt);
bool lunatik_ismonitor(lunatik_opt_t opt);
bool lunatik_issingle(lunatik_opt_t opt);
bool lunatik_isexternal(lunatik_opt_t opt);
bool lunatik_ispercpu(lunatik_opt_t opt);
```
Test `opt`, a class's or an object's, for a flag: `lunatik_isirq` holds for `LUNATIK_OPT_SOFTIRQ`
and `LUNATIK_OPT_HARDIRQ` alike, through the `LUNATIK_OPT_IRQ` bit both carry,
`lunatik_ishardirq` for `LUNATIK_OPT_HARDIRQ` alone, and each of the others for the flag it names:
`lunatik_ispercpu` tells the `percpu` set [`lunatik_getpercpu`](#lunatik_getpercpu) returns from a
runtime. Defined as macros.

---

## Runtime

### lunatik\_runtime
```C
int lunatik_runtime(lunatik_object_t **pruntime, const char *script, lunatik_opt_t opt);
```
_lunatik\_runtime()_ creates a new `runtime` environment then loads and runs the script
`/lib/modules/lua/<script>.lua` as the entry point for this environment.
It _must_ only be called from _process context_.
The `runtime` environment is a Lunatik object that holds
a [Lua state](https://www.lua.org/manual/5.5/manual.html#lua_State).
Lunatik objects are special
Lua [userdata](https://www.lua.org/manual/5.5/manual.html#2.1)
which also hold
a [lock type](https://docs.kernel.org/locking/locktypes.html) and
a [reference counter](https://docs.kernel.org/core-api/kref.html).
`opt` selects the context the `runtime` environment runs in.
With `LUNATIK_OPT_NONE`, _lunatik\_runtime()_ will use a
[mutex](https://docs.kernel.org/locking/mutex-design.html)
for locking the `runtime` environment and the
[GFP\_KERNEL](https://www.kernel.org/doc/html/latest/core-api/memory-allocation.html)
flag for allocating new memory later on
[lunatik\_run()](#lunatik_run) calls.
With `LUNATIK_OPT_SOFTIRQ` or `LUNATIK_OPT_HARDIRQ`, it will use a
[spinlock](https://docs.kernel.org/locking/locktypes.html#raw-spinlock-t-and-spinlock-t),
taken with bottom halves off, or with interrupts off for `LUNATIK_OPT_HARDIRQ` and wherever
interrupts are already off, and
[GFP\_ATOMIC](https://www.kernel.org/doc/html/latest/core-api/memory-allocation.html)
once the script has loaded.
_lunatik\_runtime()_ opens the Lua standard libraries
[present on Lunatik](guide/04-lua.md).
A softirq or hardirq runtime opens every one of them but `io`, and its `lunatik` library carries
only `lunatik.cpu` and `lunatik._ENV`.
If successful, _lunatik\_runtime()_ sets the address pointed by `pruntime` and
[Lua's extra space](https://www.lua.org/manual/5.5/manual.html#lua_getextraspace)
with a pointer for the new created `runtime` environment,
sets the _reference counter_ to `1` and then returns `0`.
The script's first return value stays on the state's stack, at index `1`, below what a handler
pushes.
The script's body receives no argument: its `...` is empty. Only `lunatik.runtime` and
`lunatik.percpu`, called from a script, hand the body objects.
Otherwise, it returns `-ENOMEM`, if insufficient memory is available;
`-EOPNOTSUPP`, if `opt` is `LUNATIK_OPT_HARDIRQ` on a kernel built with `CONFIG_PREEMPT_RT`,
where that spinlock sleeps, before the script runs;
or `-ENOEXEC`, if it fails to load or run the `script`, and logs the error with `pr_err`.

#### Example: lunatik\_runtime
```Lua
-- /lib/modules/lua/mydevice.lua
function myread(len, off)
	return "42"
end
```

```C
static lunatik_object_t *runtime;

static int __init mydevice_init(void)
{
	return lunatik_runtime(&runtime, "mydevice", LUNATIK_OPT_NONE);
}
```

### lunatik\_stop
```C
int lunatik_stop(lunatik_object_t *runtime);
```
_lunatik\_stop()_
[closes](https://www.lua.org/manual/5.5/manual.html#lua_close)
the
[Lua state](https://www.lua.org/manual/5.5/manual.html#lua_State)
created for this `runtime` environment and decrements the
[reference counter](https://docs.kernel.org/core-api/kref.html).
Once the reference counter is decremented to zero, the
[lock type](https://docs.kernel.org/locking/locktypes.html)
and the memory allocated for the `runtime` environment are released.
If the `runtime` environment has been released, it returns `1`;
otherwise, it returns `0`.
A hook the script registers with the kernel holds a reference of its own,
so it is _lunatik\_stop()_, and not a [lunatik\_putobject()](#lunatik_putobject)
of the caller's reference, that closes a `runtime` a hook still holds.
Call it from process context and never from the runtime's own code: from a handler dispatched on
it, the close waits on the lock that task holds, which [`lunatik_isowner`](#lunatik_isowner)
tells, and from its script body it closes the state that is running. Nor call it under RTNL when
the script may have registered a netdevice notifier, whose release unregisters it and takes RTNL.
A holder in atomic context drops its reference with [lunatik\_putobject()](#lunatik_putobject)
instead.

### lunatik\_copyobjects
```C
int lunatik_copyobjects(lua_State *Lto, lua_State *Lfrom, int ixfrom, int nobjects);
```
Clones onto `Lto`, in order, the `nobjects` Lunatik objects `Lfrom` holds from `ixfrom`, which may
be negative to count from `Lfrom`'s top. It carries objects and nothing else: a value that is not a
Lunatik object fails it with `invalid object` and an object marked `SINGLE` with
`cannot share SINGLE object`, each numbered from 1 at `ixfrom`, as in
`bad argument #2 to 'resume' (invalid object)`; a process-context object copied into a softirq or
hardirq runtime with `'<class>': process-context class in interrupt-context runtime`; and more
objects than `Lto`'s stack takes with `too many objects`. On failure it returns the status of the
[protected call](https://www.lua.org/manual/5.5/manual.html#lua_pcall) and leaves the message on
`Lto`, which the caller pops; on success it returns `LUA_OK`.

### lunatik\_run
```C
void lunatik_run(lunatik_object_t *runtime, <inttype> (*handler)(...), <inttype> &ret, ...);
```
_lunatik\_run()_ locks the `runtime` environment and calls the `handler`
passing the associated Lua state as the first argument followed by the variadic arguments.
`ret` is set with `-ENXIO`, and the handler does not run, when the Lua state has been closed, when
the script body is still running, as it is when a hook armed from the body fires, and, for a
`percpu` object, when the runtime of this CPU is not published yet; if the calling task already
holds the runtime's lock, a dispatch from the runtime's own code, with `-EDEADLK`, and the handler
does not run either; otherwise, `ret` is set with the result of `handler(L, ...)` call.
Around that call it records the stack pointer in the runtime's `cstack`, from which Lua's bound on
nested C calls counts, raising `C stack overflow` past five eighths of the kernel stack.
Then, it restores the Lua stack and unlocks the `runtime` environment.
A process runtime is locked with a mutex, so _lunatik\_run()_ on it is called from a context that
may sleep.
A `percpu` object, which the caller keeps referenced across the call, is resolved first to the
runtime of the CPU the caller runs on, and the caller stays on that CPU until the call returns:
with preemption off for a softirq or hardirq set, with migration off for a process one.
It is defined as a macro.

#### Example: lunatik\_run
```C
typedef struct myread_s {
	char __user *buf;
	size_t len;
	loff_t *off;
	ssize_t ret;
} myread_t;

static int l_read(lua_State *L)
{
	myread_t *ctx = lua_touserdata(L, 1);
	size_t llen;
	const char *lbuf;
	loff_t off;

	lua_getglobal(L, "myread");
	lua_pushinteger(L, ctx->len);
	lua_pushinteger(L, *ctx->off);
	lua_call(L, 2, 2); /* calls myread(len, off) */

	lbuf = lua_tolstring(L, -2, &llen);
	llen = min(ctx->len, llen);
	off = (loff_t)luaL_optinteger(L, -1, *ctx->off + llen);
	if (copy_to_user(ctx->buf, lbuf, llen) != 0) {
		ctx->ret = -EFAULT;
		return 0;
	}

	*ctx->off = off;
	ctx->ret = (ssize_t)llen;
	return 0;
}

static ssize_t mydevice_read(struct file *f, char __user *buf, size_t len, loff_t *off)
{
	ssize_t ret;
	lunatik_object_t *runtime = (lunatik_object_t *)f->private_data;
	myread_t ctx = {.buf = buf, .len = len, .off = off};

	lunatik_run(runtime, lunatik_catch, ret, l_read, &ctx, "read");
	return ret == 0 ? ctx.ret : ret;
}
```
Everything that can raise, the callback, pushing its arguments, reading what it returned and any
allocation, runs inside `l_read`, under the protected call [`lunatik_catch`](#lunatik_catch) makes: a
raise with no handler is a `BUG()`.

### lunatik\_handle
```C
void lunatik_handle(lunatik_object_t *runtime, <inttype> (*handler)(...), <inttype> &ret, ...);
```
Runs `handler(L, ...)` on `runtime`'s state and restores the stack. Unlike `lunatik_run`, it
takes no lock, does not resolve a `percpu` object, does not check that the state is open or
ready, and records no stack pointer: the caller already runs inside the runtime, holding its lock
or in its script body, and passes a plain runtime whose state it knows is open. Defined as a macro.

### lunatik\_registering
```C
void lunatik_registering(struct task_struct *registrant, <statement> call);
bool lunatik_isregistrant(struct task_struct *registrant);
void lunatik_runcallback(struct task_struct *registrant, lunatik_object_t *runtime,
	<inttype> (*handler)(...), <inttype> &ret, ...);
```
A kernel registration that delivers its callbacks inside the call, on the registering task, as
`register_netdevice_notifier` replays a `REGISTER` for each device and `hid_register_driver` probes
the devices already on the bus, delivers them while the script body runs, where
[`lunatik_run`](#lunatik_run) answers `-ENXIO`. `lunatik_registering` runs `call` with the calling
task in `registrant`, a field of the binding's own object, and clears it after; nothing in `call`
may raise. `lunatik_isregistrant` returns `true` on that task, in task context, while `call` runs,
and `lunatik_runcallback` then runs the callback through [`lunatik_handle`](#lunatik_handle), with no
lock, since the body holds none, and through `lunatik_run` everywhere else: an interrupt taken on
that task, and a callback of the same object on another task, are refused as before. The field is
read without a lock, as `lunatik_rtnl` is: only the task that wrote it can find itself there.
A callback delivered this way runs holding what the registration holds, a device lock among them, and
a binding whose registration would take it again refuses one made from such a callback with
[`LUNATIK_ERR_REPLAY`](#lunatik_err_closed), as `hid.register` and a hid driver's `stop` do.
Defined as macros.

### lunatik\_cpcall
```C
int lunatik_cpcall(lua_State *L, lua_CFunction f, void *ud);
```
Calls the C function `f` in protected mode with `ud` as its only argument, a light userdata, as
Lua 5.1's `lua_cpcall` did, and returns the status of the
[protected call](https://www.lua.org/manual/5.5/manual.html#lua_pcall), leaving the error on the
stack when it fails; what `f` returns is dropped. A handler of `lunatik_run` whose work can raise passes its
arguments and its result in a context `ud` points to and does that work in `f`, as the example of
`lunatik_run` does through [`lunatik_catch`](#lunatik_catch).

### lunatik\_catch
```C
int lunatik_catch(lua_State *L, lua_CFunction f, void *ud, const char *name);
```
Calls `f` with `ud` through [`lunatik_cpcall`](#lunatik_cpcall) and returns `0`; when `f` raises, it logs
the error read through [`lunatik_errmsg`](#lunatik_errmsg) followed by `name`, rate limited and under the
`pr_fmt` of the file that calls it, and returns `-ECANCELED`. It is the handler a binding gives
`lunatik_run` or `lunatik_handle` for a callback: `f` pushes the callback's arguments, calls it and reads
what it returns, taking its input from `ud` and leaving its result there, and `name` says which callback
failed, as `read` does in the example of `lunatik_run`.

### lunatik\_opterrno
```C
int lunatik_opterrno(lua_State *L, int ix);
```
Returns the errno a callback answered with at `ix`: `0` for nil or none, and the value itself for an
integer from `-MAX_ERRNO` to `0` outside the kernel's own block, `-ERESTARTSYS` to `-ENOGRACE`, which
include/linux/errno.h keeps from user programs; any other value raises `invalid errno`, which
[`lunatik_catch`](#lunatik_catch) turns into `-ECANCELED`. A binding whose callback fails an operation
the kernel asked for by returning a negative errno reads that return through it, in the `f` it gives
`lunatik_catch`, and hands the result to the kernel.

### lunatik\_toruntime
```C
lunatik_object_t *lunatik_toruntime(lua_State *L);
```
Returns the `runtime` environment referenced by `L`'s
[extra space](https://www.lua.org/manual/5.5/manual.html#lua_getextraspace).
Defined as a macro.

### lunatik\_getstate
```C
lua_State *lunatik_getstate(lunatik_object_t *runtime);
```
Returns the Lua state of `runtime`, `NULL` once the runtime is closed. Defined as a macro.

### lunatik\_runtime\_class
```C
extern const lunatik_class_t lunatik_runtime_class;
```
The class of a runtime, `lunatik.runtime` in type errors. A binding that takes a runtime as an argument
checks it with `lunatik_checkobjectclass(L, ix, &lunatik_runtime_class)`.

### lunatik\_env
```C
extern lunatik_object_t __rcu *lunatik_env;
```
The `rcu.table` every runtime shares as `lunatik._ENV`, through which scripts exchange objects.
`lunatik_run.ko`, the module that runs the `/dev/lunatik` driver, creates it when it loads and
publishes it with `rcu_assign_pointer()` once it is built; when it unloads it clears it and drops
its reference a grace period later. It is `NULL` while that module is not loaded, and a runtime
created then has no `lunatik._ENV`. A reader dereferences it with `rcu_dereference()` under
`rcu_read_lock()`, and the table stays valid until that section ends; to keep the table past the
section, the reader takes a reference inside it with [`lunatik_getobject`](#lunatik_getobject),
which the pointer's own reference makes safe there.

### lunatik\_isready
```C
bool lunatik_isready(lunatik_object_t *runtime);
```
Returns `true` once `runtime` is armed, its script body returned, and until it is closed.
It reads only the object, so a task that holds a reference calls it without the runtime's lock.
`thread.run` uses it to refuse creating a thread from the script body of the runtime that calls
it, with `not allowed before the runtime is armed`. Defined as a macro.

### lunatik\_isclosing
```C
bool lunatik_isclosing(lunatik_object_t *runtime);
```
Returns `true` while `runtime` closes and its state runs the script's finalizers: a stop and a
script that fails to load clear its private before `lua_close`, and the drop of its last reference
closes it at a zero count, which a runtime has at no other time. Lua arms no `__gc` on what those
finalizers create. Defined as a macro.

### lunatik\_isowner
```C
bool lunatik_isowner(lunatik_object_t *object);
```
Returns `true` if the calling task holds `object`'s lock. `lunatik_lock` records the owner
and `lunatik_unlock` clears it, so every holder is seen, whichever route it took into the
lock. The read takes no lock: only the holder writes the field, so the only value that can
make the test true is the reader's own. `lunatik_run` reads it before it locks and answers
`-EDEADLK` to a dispatch on the task that holds the lock, and
[`lunatik_checkowner`](#lunatik_checkowner) refuses an entry point that would take the lock
its own task holds; a binding that dispatches without `lunatik_run` reads it itself.

The answer is exact for a process-context object, whose mutex is task-owned; a SOFTIRQ or
HARDIRQ class takes a spinlock, owned by a CPU and not by a task, and records whichever task
the softirq or hardirq interrupted. It answers about the object it is given: a percpu set's own
lock, which no dispatch takes, so `lunatik_run` reads it on the runtime of the CPU it resolves
and `percpu:stop()` asks each runtime of the set in turn. And it sees the calling task
only — Lua that blocks under the lock on a second task which then reaches the same lock is a
cycle no owner check can name. The entries a script reaches, the monitor, `stop`, `resume` and
`thread.run`, take a runtime's lock with `lunatik_lockkillable`, so the stop of a kernel thread
in that cycle, or a fatal signal to another task in it, ends its wait; a dispatch through
`lunatik_run` is not one of them and waits for the lock regardless.

### lunatik\_isrtnl
```C
bool lunatik_isrtnl(void);
void lunatik_setrtnl(struct task_struct *task);
extern struct task_struct *lunatik_rtnl;
```
`lunatik_isrtnl` returns `true` if the calling task is dispatching a callback under RTNL. A binding
whose kernel callback runs with RTNL held, as `notifier.netdevice`'s does, sets the task with
`lunatik_setrtnl(current)` before it runs Lua there, and after it writes back the task
`lunatik_rtnl` held before, read with `READ_ONCE(lunatik_rtnl)`, so a dispatch nested in another on
the same task leaves the outer one's in place.
RTNL is held by one task at a time, so one pointer serves every runtime and every coroutine, and
the read takes no lock: only the task that wrote the pointer can find itself there. Use it before a
kernel call that takes RTNL, such as `register_netdevice_notifier`, which would wait on the lock its
own task holds: `lunatik_checkarmed` refuses every call that may sleep there. It sees the calling
task only, which is what a softirq runtime leaves to see: nothing that holds its lock sleeps, so no
second task waits for RTNL under it. Defined as macros.

### lunatik\_isrunqueue
```C
bool lunatik_isrunqueue(void);
void lunatik_setrunqueue(unsigned long flags);
void lunatik_unsetrunqueue(unsigned long flags);
DECLARE_PER_CPU(unsigned int, lunatik_runqueue);
```
`lunatik_isrunqueue` returns `true` while the calling CPU dispatches an scx callback, which
`ops.enqueue` runs with that CPU's runqueue lock held. The scx dispatch marks itself with
`lunatik_setrunqueue(flags)`, which turns IRQs off, saving their state in `flags`, and counts one,
and ends with `lunatik_unsetrunqueue(flags)`, which counts it back and restores them: nothing but the
dispatch runs on the CPU while the marker is up, a sleepable operation included, and a nested
dispatch keeps the outer one's, as the kernel's own `printk_context` does. Unlike
[`lunatik_isrtnl`](#lunatik_isrtnl), the marker is a per-CPU counter and not one task pointer: the
runqueue lock is per-CPU, so several CPUs run a callback at once, each under its own, and no single
pointer can hold them all. Defined as macros.

### lunatik\_iskthread
```C
bool lunatik_iskthread(void);
```
Returns `true` if the calling task is a kernel thread, one `thread.run` or the kernel started, and
not a task that entered from userspace, a `device` file operation's or the CLI's. What ends a wait
differs by the answer: a kernel thread is stopped, which sets the flag an interruptible wait reads
and no fatal signal, so `lunatik_lockkillable` waits interruptibly there and killably elsewhere,
and `thread.shouldstop` asks `kthread_should_stop` only there. Defined as a macro.

### lunatik\_checkcontext
```C
void lunatik_checkcontext(lua_State *L, const char *name, lunatik_opt_t opt);
```
Raises `runtime context mismatch: <name> needs <context>` if the context of `L`'s runtime does not
match `opt`, where `name` names what needs the context, the class whose constructor or method calls
it, and `<context>` is `process`, `softirq` or `hardirq`, as `opt` says. Context is determined by
the SOFTIRQ/HARDIRQ bits: a SOFTIRQ class must run in a `softirq` runtime, a HARDIRQ class in a
`hardirq` runtime, and a process-context class in a process runtime. Use it alone in an entry point
that needs the context and registers nothing, which a finalizer may then call as the runtime
closes.

### lunatik\_checkruntime
```C
lunatik_object_t *lunatik_checkruntime(lua_State *L, const char *name, lunatik_opt_t opt);
```
Returns the runtime associated with `L` after
[`lunatik_checkcontext`](#lunatik_checkcontext) and then
[`lunatik_checkclosing`](#lunatik_checkclosing) pass for it. A binding's constructor calls it to
enforce that a class is only instantiated in a compatible runtime, and that a finalizer that runs
as the runtime closes registers nothing the runtime would dispatch.

### lunatik\_optcontext
```C
lunatik_opt_t lunatik_optcontext(lua_State *L, int ix);
```
Reads the context name at `ix`, `"process"`, the default, `"softirq"` or `"hardirq"`, and returns
`LUNATIK_OPT_NONE`, `LUNATIK_OPT_SOFTIRQ` or `LUNATIK_OPT_HARDIRQ`. Raises
`invalid option '<name>'` for any other string, as `luaL_checkoption` does.

### lunatik\_checkclass
```C
void lunatik_checkclass(lua_State *L, const lunatik_class_t *class);
```
Raises `'<name>': process-context class in interrupt-context runtime` when `L`'s runtime is a
softirq or hardirq one and `class->opt` carries neither `LUNATIK_OPT_SOFTIRQ` nor
`LUNATIK_OPT_HARDIRQ`: an object whose lock is a mutex cannot live there.

### lunatik\_cannotsleep
```C
bool lunatik_cannotsleep(lua_State *L, bool s);
```
Returns `true` when `s` holds and `L`'s runtime is a softirq or hardirq one. An entry point that
would sleep when `s` holds tests it and refuses rather than deadlocking the machine:
[`lunatik_checkarmed`](#lunatik_checkarmed) passes `lunatik_isready` as `s`. Defined as a macro.

### lunatik\_checkarmed
```C
void lunatik_checkarmed(lua_State *L);
```
Raises a Lua error, `"not allowed once the runtime is armed"`, when `L` belongs to an
interrupt-context runtime whose script body returned. An IRQ runtime is process context only while
its script body runs, so a call that may sleep is allowed there and must be refused afterwards,
when the runtime lock is a spinlock: from a hook or a handler, and from the `resume` of such a
runtime. Use it in an entry point that reaches a sleeping kernel call, where `lunatik_checkruntime`
answers the different question of whether the class matches the runtime at all. It calls
[`lunatik_checkrtnl`](#lunatik_checkrtnl) first, so the same entry point refuses under RTNL in any
runtime, the replay a netdevice registration delivers in a script body that has not armed yet
included.

### lunatik\_checkclosing
```C
void lunatik_checkclosing(lua_State *L);
```
Raises a Lua error, `"not allowed while the runtime closes"`, when
[`lunatik_isclosing`](#lunatik_isclosing) holds for `L`'s runtime: from a finalizer its close
runs, in whatever coroutine. A registration made there would hold a runtime that never dispatches
again: use it in an entry point that registers one without
[`lunatik_checkruntime`](#lunatik_checkruntime), which runs it.

### lunatik\_checkrtnl
```C
void lunatik_checkrtnl(lua_State *L);
```
Raises a Lua error, `"not allowed under RTNL"`, when [`lunatik_isrtnl`](#lunatik_isrtnl) holds: from
a callback dispatched under RTNL, in whatever runtime or coroutine the calling task runs.
[`lunatik_checkarmed`](#lunatik_checkarmed) calls it, so every entry point that may sleep refuses there.

### lunatik\_checkrunqueue
```C
void lunatik_checkrunqueue(lua_State *L);
```
Raises a Lua error, `"not allowed under the runqueue lock"`, when
[`lunatik_isrunqueue`](#lunatik_isrunqueue) holds: from an scx callback, whose wakeup of a task
would take the runqueue lock the CPU already holds. `completion:complete` uses it, since it wakes a
waiter; a mailbox's `send` wakes its own through that method, and raises there too.

### lunatik\_checkowner
```C
void lunatik_checkowner(lua_State *L, lunatik_object_t *runtime);
```
Raises a Lua error, `"not allowed from the runtime itself"`, when [`lunatik_isowner`](#lunatik_isowner)
holds for `runtime`: the calling task is inside it, a callback, a file operation, a thread body or a
resumed body, and an entry point that takes its lock would wait on itself. `runtime:stop()` and
`percpu:stop()` use it, since the close locks the runtime it closes; so do a monitored method,
which locks the object it runs on and is `runtime:resume()`'s route into the lock, `percpu:resume()`,
which locks each runtime it resumes, and `thread.run`, which passes the body's arguments under the
runtime's lock.

### lunatik\_checkirqs
```C
void lunatik_checkirqs(lua_State *L);
```
Raises a Lua error, `"not allowed with IRQs disabled"`, when the calling CPU runs with interrupts
off: in every callback of a hardirq runtime, a probe's handlers among them, and in a softirq
runtime's callback reached with them already off. A lock the kernel only takes with interrupts off,
a task's siglock among them, may then be held by the CPU itself, so an entry point whose kernel call
takes one refuses there, as `signal.kill` does. It reads `irqs_disabled()` rather than the runtime's
context, which says how its lock is taken and not the state of the CPU it runs on.

### lunatik\_checkhardirq
```C
void lunatik_checkhardirq(lua_State *L);
```
Raises a Lua error, `"not allowed in a hardirq runtime"`, when `L`'s runtime is a hardirq one. A
constructor whose object no callback of such a runtime can use calls it, as `netlink.channel.new`
does, whose send re-enables bottom halves where an nlmon tap is up. It reads the runtime's context
rather than the CPU's state, so the refusal comes from the script body, which runs with interrupts on.

### lunatik\_printk
```C
void lunatik_printk(const char *fmt, ...);
```
Writes to the kernel log as `printk` does, at the level a `KERN_*` prefix of `fmt` names, from any
context. While [`lunatik_isrunqueue`](#lunatik_isrunqueue) holds, it writes as the scheduler's
`printk_deferred` does, which no module can call: through `vprintk_emit` at `LOGLEVEL_SCHED`, which
stores the line at once and leaves the console to an irq_work, since flushing it there would wake a
task waiting on the console, whose wakeup takes the runqueue lock the CPU holds.

### lunatik\_percpudata
```C
lunatik_object_t *lunatik_percpudata(lua_State *L, const lunatik_class_t *class, size_t size);
```
Returns the object of `class` a `percpu` object holds for its runtimes: the first runtime to ask
creates it, as `lunatik_createobject(class, size, LUNATIK_OPT_NONE)` does, with its private zeroed;
the following ones get the same object, so every runtime sees one. The `percpu` object owns it:
`percpu:stop()` closes it (`lunatik_closeprivate`, which runs the class's `release` in process
context) before closing the runtimes, then drops it, and an object with such data outstanding is
released by `stop`, never by collection. A registration a script makes once for all its runtimes,
a netfilter hook, say, lives in the private of such an object, with the class's `release`
unregistering it. Only the script body may ask, while the runtime loads: afterwards it raises
`not allowed once the runtime is armed`. It raises `not enough memory` too. Returns `NULL` on a
plain runtime, which has no runtimes to share with;
[`lunatik_getpercpu`](#lunatik_getpercpu) tells the two apart.

### LUNATIK\_PERCPUDATA (macro)
```C
#define LUNATIK_PERCPUDATA(prefix, cname, T, free)
```
Defines `static const lunatik_class_t prefix_class`, named `cname`, for the data a `percpu` object
holds for the registrations its runtimes share, as [`lunatik_percpudata`](#lunatik_percpudata)
creates it: a private that is a `struct hlist_head` of `T` entries linked through their
`struct hlist_node node`, whose `release`, `prefix_release`, unlinks every entry and passes it to
`free`. For example,
`LUNATIK_PERCPUDATA(luaprobe_kprobes, "probe.kprobes", luaprobe_t, luaprobe_disarm)`
defines `luaprobe_kprobes_class`.

### lunatik\_getpercpu
```C
lunatik_object_t *lunatik_getpercpu(lua_State *L);
```
Returns the `percpu` object owning the runtime of `L`, or `NULL` on a plain runtime. Defined as a
macro.

### lunatik\_getcpu
```C
#define LUNATIK_CPU_NONE	(-1)
int lunatik_getcpu(lua_State *L);
bool lunatik_hascpu(lua_State *L);
```
`lunatik_getcpu` returns the CPU id the runtime of `L` serves in its `percpu` set, and
`LUNATIK_CPU_NONE` on a plain runtime; `lunatik_hascpu` tells the two apart. Defined as macros.

### lunatik\_checkpercpu
```C
void lunatik_checkpercpu(lua_State *L);
```
Raises `not allowed in a percpu runtime` when `L`'s runtime belongs to a `percpu` set. A
constructor whose registration cannot be shared by the set calls it.

---

## Object Lifecycle

### lunatik\_newobject
```C
lunatik_object_t *lunatik_newobject(lua_State *L, const lunatik_class_t *class, size_t size, lunatik_opt_t opt);
```
_lunatik\_newobject()_ allocates a new Lunatik object and pushes a userdata
containing a pointer to the object onto the Lua stack.

`object->opt` is computed as `opt | class->opt`: all class flags are inherited by the instance.
`opt` may add flags on top (e.g. `LUNATIK_OPT_SOFTIRQ` or `LUNATIK_OPT_HARDIRQ` for a non-sleepable runtime instance).

- `LUNATIK_OPT_MONITOR` wraps method calls with the object lock only for a class whose `opt`
  carries it, where it is already inherited: the monitored metatable is registered only for such
  a class, so for any other class `lunatik_newobject` and `lunatik_cloneobject` raise
  `'<name>': metatable not found`.
- Pass `LUNATIK_OPT_SINGLE` for a private, non-shareable instance. The object cannot be cloned or
  passed to another runtime via `_ENV` or `resume`. `SINGLE` cancels `MONITOR` inheritance: a
  `SINGLE` instance of a `MONITOR` class does **not** get monitor wrappers, since non-shared
  objects do not need them.
- Pass `LUNATIK_OPT_NONE` (`0`) to inherit only the class flags.

It allocates `size` bytes for the object's private data, unless `LUNATIK_OPT_EXTERNAL` is set in
`class->opt`, in which case `object->private` is expected to be set by the caller. The private is
zeroed and comes from the runtime's allocator, `GFP_ATOMIC` in a softirq or hardirq runtime once
it is armed; it is freed with [`lunatik_free`](#lunatik_free) after `release`.

The userdata's `__gc` drops the reference the object is created with. In a state that is closing,
where Lua arms no `__gc` (see [`lunatik_isclosing`](#lunatik_isclosing)), the state holds that
reference instead and drops it once `lua_close` has run every finalizer.

Raises `'<name>': process-context class in interrupt-context runtime`; `'<name>': metatable not
found` when the class's metatables are not in this state's registry, which
[`lunatik_require`](#lunatik_require) creates beforehand; and `not enough memory`.

### lunatik\_createobject
```C
lunatik_object_t *lunatik_createobject(const lunatik_class_t *class, size_t size, lunatik_opt_t opt);
```
_lunatik\_createobject()_ creates a Lunatik object independently of any Lua
state. This is intended for objects created in C that will be shared
with Lua runtimes later via `lunatik_cloneobject`.

Like `lunatik_newobject`, `object->opt` is computed as `opt | class->opt`.
It allocates with `GFP_ATOMIC` when `opt | class->opt` carries `LUNATIK_OPT_SOFTIRQ` or
`LUNATIK_OPT_HARDIRQ`, and with `GFP_KERNEL` otherwise, so a process-context object is created
only where the caller may sleep. The private is `size` zeroed bytes; the call is not for a
`LUNATIK_OPT_EXTERNAL` class, whose private it would allocate and never free.
Returns a pointer to the `lunatik_object_t` on success, or `NULL` if memory allocation fails.

### lunatik\_require
```C
void lunatik_require(lua_State *L, const lunatik_class_t *class);
void lunatik_newclasses(lua_State *L, const lunatik_class_t **classes);
```
Creates the class's metatables in the registry of `L` from its `methods`, the monitored one too
for a `LUNATIK_OPT_MONITOR` class, unless `L` has them already. It opens no library and adds no
`package.loaded` entry. A function that creates an object of its class in a state whose script
may not have required the library calls it before [`lunatik_newobject`](#lunatik_newobject), as
`luadata_new` does. `lunatik_newclasses` requires each class of a `NULL`-terminated array, as the
opener [`LUNATIK_NEWLIB`](#lunatik_newlib) defines does, and an opener written by hand calls it.
Raises `not enough memory`.

### lunatik\_cloneobject
```C
void lunatik_cloneobject(lua_State *L, lunatik_object_t *object);
```
_lunatik\_cloneobject()_ pushes `object` onto the Lua stack as a userdata with the correct
metatable, and takes no reference: the userdata's `__gc` drops one, which the caller hands over
or takes, as [`lunatik_pushobject`](#lunatik_pushobject) does; in a closing state the state drops
it instead, as [`lunatik_newobject`](#lunatik_newobject) describes. It calls
[`lunatik_require`](#lunatik_require) first, so the object reaches a state whose script never
required its library; where that creates the metatables, `L` holds the class's `owner` until it
closes, as `require` holds the module of a library it opens.
Raises `'<name>': cannot share SINGLE object` for a `LUNATIK_OPT_SINGLE` object,
`'<name>': process-context class in interrupt-context runtime`, `'<name>': metatable not found`
for a `LUNATIK_OPT_MONITOR` object of a class that does not carry the flag, and `not enough
memory`; so it runs under a protected call.

### lunatik\_pushobject
```C
void lunatik_pushobject(lua_State *L, lunatik_object_t *object);
```
Clones `object` onto `L`, as [`lunatik_cloneobject`](#lunatik_cloneobject) does, and then takes
the reference the new userdata's `__gc` drops, so the caller keeps its own. It raises what
`lunatik_cloneobject` raises, before the reference is taken.

Use together with `lunatik_createobject` for C-owned objects that must be passed to Lua:
```C
static int l_share(lua_State *L)
{
	lunatik_object_t *obj = (lunatik_object_t *)lua_touserdata(L, 1);

	lunatik_pushobject(L, obj);
	lua_setglobal(L, "foo");
	return 0;
}

static int p_share(lua_State *L, lunatik_object_t *obj)
{
	return lunatik_cpcall(L, l_share, obj);
}

obj = lunatik_createobject(&luafoo_class, sizeof(foo_t), LUNATIK_OPT_NONE);
lunatik_run(runtime, p_share, ret, obj);
```
The push runs in `l_share`, under the protected call, and stores the object before `l_share`
returns, since `lunatik_cpcall` drops what it returns.

### lunatik\_getobject
```C
void lunatik_getobject(lunatik_object_t *object);
```
Increments the [reference counter](https://docs.kernel.org/core-api/kref.html) of `object`.

### lunatik\_trygetobject
```C
bool lunatik_trygetobject(lunatik_object_t *object);
```
Takes a reference on an object found under `rcu_read_lock()` without one held, as an
`rcu.table` entry hands its readers, and returns `true`; returns `false`, taking none, when the
count is zero: the object is being released, and the reader treats it as absent. The object's
memory outlives the grace period after its release, which is what lets the count be read there.
`lunatik_getobject` is for a holder of a reference.

### lunatik\_putobject
```C
int lunatik_putobject(lunatik_object_t *object);
```
Decrements the [reference counter](https://docs.kernel.org/core-api/kref.html) of `object`.
Returns `1` when it dropped the last reference, and `0` otherwise. The release runs at once, on the
calling task, unless [`lunatik_isatomic`](#lunatik_isatomic) holds there: it then runs on a kernel
worker, on the object's own `work`, so a release that sleeps holds no other deferred release. The
object's memory is freed after an RCU grace period once the release has run.

### lunatik\_isatomic
```C
bool lunatik_isatomic(void);
```
Returns `true` when the calling task runs in softirq or hardirq context, or with bottom halves or
interrupts off, as under every lock of a softirq or hardirq object: `irq_count() || irqs_disabled()`.
A plain spinlock or `preempt_disable()` in process context, which no lock of the core takes, does not
count. Defined as a macro.

### lunatik\_closeobject
```C
int lunatik_closeobject(lua_State *L);
int lunatik_deleteobject(lua_State *L);
```
Methods for a class's `methods` table. `lunatik_closeobject`, for `close` and `__close`, closes
the object at index `1` through [`lunatik_closeprivate`](#lunatik_closeprivate); its userdata
stays, holding its reference. `lunatik_deleteobject`, for `__gc`, drops the reference the
userdata holds and releases the object when it was the last. Both raise `invalid object` when
index `1` holds no Lunatik object, and `lunatik_closeobject` raises `object of another class` when
the object's own `__close` is not `lunatik_closeobject`. `lunatik_closeobject` also raises
`not allowed with IRQs disabled`, through [`lunatik_checkirqs`](#lunatik_checkirqs), when called
with interrupts off, as in a probe's handler: the class's `release` runs in the caller's context,
where the CPU may hold a lock it takes, `bpf_map_put`'s `map_idr_lock` among them, and only the
drop of the object's last reference is deferred to a worker. Only an object of an
interrupt-context class reaches it there, since `lunatik_newobject` and `lunatik_cloneobject` refuse
a process-context class in an interrupt-context runtime.

---

## Object Access

### lunatik\_checkobject
```C
lunatik_object_t *lunatik_checkobject(lua_State *L, int i);
```
Returns the Lunatik object at stack position `i`. Raises a Lua error if the value is not a
Lunatik object. Defined as a macro.

### lunatik\_toobject
```C
lunatik_object_t *lunatik_toobject(lua_State *L, int i);
```
Returns the pointer stored in the userdata at stack position `i`, without any check. The value
must be a Lunatik object's userdata: a value that is no userdata dereferences `NULL`, and any
other userdata returns whatever its first word holds. Use `lunatik_checkobject`, or
[`lunatik_getregistryobject`](#lunatik_getregistryobject) for a value read from the registry.
Defined as a macro.

### lunatik\_checkshareable
```C
lunatik_object_t *lunatik_checkshareable(lua_State *L, int ix);
```
Returns the Lunatik object at `ix`, as `lunatik_checkobject` does, and raises
`cannot share SINGLE object` when it is `LUNATIK_OPT_SINGLE`: for a value about to be handed to
another runtime.

### lunatik\_checkobjects
```C
int lunatik_checkobjects(lua_State *L, int ixfrom);
```
Checks every argument from `ixfrom` to the top of the stack with
[`lunatik_checkshareable`](#lunatik_checkshareable) and returns how many there are, `0` when the
call has none there: for the objects a function takes last and hands to another runtime with
[`lunatik_copyobjects`](#lunatik_copyobjects). That copy refuses the same values in the other
state, numbered from the first it copies; this check numbers each by its position in the call.

### LUNATIK\_PRIVATECHECKER
```C
#define LUNATIK_PRIVATECHECKER(checker, T, cls, ...)
#define LUNATIK_PRIVATECHECKERS(checker, T, tname, ...)
```
Generates a `static inline` function `T checker(lua_State *L, int ix)` that returns
`object->private` cast to `T`, after proving three things about the value at `ix`, each with a
Lua error: it is a Lunatik object (`lunatik_checkobject`), it is of the class `cls`, whose
`name` the type error quotes, and its private is set, which rules out a closed object. The
second form is for a family of classes sharing one checker: `...` lists the classes it accepts,
and `tname` is the name the type error quotes. The first form's optional `...` are further
validation statements, run with `L`, `ix`, `object` and `private` in scope, before `return
private`.

### LUNATIK\_INTEGERGETTER
```C
#define LUNATIK_INTEGERGETTER(name, checker, expr)
```
Defines the method `static int name(lua_State *L)`, which takes the object at index 1 with
`checker(L, 1)` as `private`, of the type `checker` returns, pushes `expr`, which reads `private`,
with `lua_pushinteger` and returns 1: the getter of one integer of an object. `checker` is any
function of `(lua_State *L, int ix)`, one [`LUNATIK_PRIVATECHECKER`](#lunatik_privatechecker)
defines among them.

### lunatik\_argcheckclass
```C
void lunatik_argcheckclass(lua_State *L, int ix, lunatik_object_t *object, const lunatik_class_t *cls);
```
Raises a type error naming `cls->name` unless `object`, the Lunatik object at `ix`, is of that
class. Defined as a macro.

### lunatik\_checkobjectclass
```C
lunatik_object_t *lunatik_checkobjectclass(lua_State *L, int ix, const lunatik_class_t *cls);
```
Returns the Lunatik object at `ix` after proving it is one and is of the class `cls`, raising a
Lua error otherwise: the checkers above, for a method that needs the object itself, not only its
private.

---

## Locking

### lunatik\_lock
```C
void lunatik_lock(lunatik_object_t *object);
void lunatik_unlock(lunatik_object_t *object);
```
Take and release `object`'s lock: a mutex for a process-context object; for a SOFTIRQ or HARDIRQ
one, a spinlock, taken with `spin_lock_irqsave` for HARDIRQ or where interrupts are already off,
and with `spin_lock_bh` otherwise. `lunatik_lock` records the calling task as the owner and
`lunatik_unlock` clears it, which is what [`lunatik_isowner`](#lunatik_isowner) reads. A raise
between the two skips the unlock, so what runs under the lock and can raise runs in a protected
call, as the example of `lunatik_run` does through `lunatik_cpcall`. A process-context object is
locked only where the caller may sleep.

### lunatik\_lockkillable
```C
int lunatik_lockkillable(lunatik_object_t *object);
```
Like `lunatik_lock`, but the wait for a process-context object's mutex ends early, returning
`-EINTR` without the lock: on a kernel thread, on its stop, since the wait is interruptible there;
on any other task, on a fatal signal. A SOFTIRQ or HARDIRQ object is locked as `lunatik_lock`
does, and it returns `0`. The entries a script reaches take a runtime's lock through it, and
`lunatik_try` raises the `EINTR`. Sparse cannot read a lock taken only on a `0` return, so through
6.19 `make C=1` reports a context imbalance at every caller, however it unlocks.

### lunatik\_closeprivate
```C
void lunatik_closeprivate(lunatik_object_t *object);
```
Takes `object`'s lock, detaches its private (`object->private = NULL`) and unlocks; then, outside
the lock, runs the class's `release` on the private and frees it, unless the class is
`LUNATIK_OPT_EXTERNAL`. It is how a `close` or a `stop` ends an object before its last reference
goes: the userdata stays, and a checker from
[`LUNATIK_PRIVATECHECKER`](#lunatik_privatechecker) refuses it. A second call finds no private
and does nothing. It takes the lock, so it is not called under it: a method the monitor wraps
holds it, which is why a `close` is left unwrapped.

---

## Registry and Attach/Detach

The registry pattern keeps pre-allocated objects alive across `lunatik_run` calls without
exposing them to the GC:

```C
/* registration, once, at hook setup */
lunatik_attach(L, obj, field, luafoo_attach, opt);

/* use, on each callback */
lunatik_object_t *o = lunatik_getregistryobject(L, obj->field);
if (o != NULL)
	luafoo_reset(o, ...);
lua_pop(L, 1);

/* teardown, on unregister */
lunatik_detach(runtime, obj, field);
```

### lunatik\_register
```C
void lunatik_register(lua_State *L, int ix, const void *key);
```
Stores the value at stack index `ix` in `LUA_REGISTRYINDEX` at `key` and leaves the stack as it
found it. `key` is an address the caller owns for the life of the entry: an object's `private`, or
a `static const char` the binding declares for a slot of its own.

### lunatik\_unregister
```C
void lunatik_unregister(lua_State *L, const void *key);
```
Removes the value stored in `LUA_REGISTRYINDEX` at `key`.

### lunatik\_tryregister
```C
void lunatik_tryregister(lua_State *L, const void *key, lua_CFunction f, void *ctx);
```
Stores the value on top of the stack in `LUA_REGISTRYINDEX` at `key` and then calls `f` with `ctx` through
[`lunatik_cpcall`](#lunatik_cpcall), where `f` reads the value with `lunatik_getregistry(L, key)`. The entry
stays unless `f` raises: then it is removed, and the error is raised again. A failure `f` reports without
raising, an errno it leaves in `ctx` say, leaves the entry, and the caller removes it with
[`lunatik_unregister`](#lunatik_unregister). It is for a callback that acquires what a later one releases, as
a device's `open` and its `release`: a store that fails for lack of memory raises before `f` runs, and the
removal allocates nothing. It raises, so it is called in the `f` given to [`lunatik_catch`](#lunatik_catch).

### lunatik\_registerobject
```C
void lunatik_registerobject(lua_State *L, int ix, lunatik_object_t *object);
```
Stores the value at `ix`, typically the options table holding the callback, under the key
`object->private`, where a handler reads it with `lunatik_getregistry(L, private)`, and the
userdata on top of the stack, which must be `object`'s, under the key `object`, keeping it from
collection until `lunatik_unregisterobject`. When it raises, for lack of memory or with
`C stack overflow`, it keeps neither value and closes the object as
[`lunatik_closeprivate`](#lunatik_closeprivate) does, so the class's `release` runs on the calling
task before the raise. Call it with the object's userdata on top, as right after `lunatik_newobject`,
once `release` can take the object as it is, and where `release` may run.

### lunatik\_registerhandle
```C
void lunatik_registerhandle(lua_State *L, int ix, const void *private, const void *key);
```
Does what [`lunatik_registerobject`](#lunatik_registerobject) does under keys the caller names: the
value at `ix` goes under `private` and the userdata on top of the stack under `key`. It is for a
handler the kernel gives `key` and not the object, which it then reads with
[`lunatik_getregistryobject`](#lunatik_getregistryobject). When it raises, `private` holds nothing and
`key` what it held before the call, and the object on top of the stack is closed the same way. The
binding clears each key with
[`lunatik_unregister`](#lunatik_unregister).

### lunatik\_unregisterobject
```C
void lunatik_unregisterobject(lua_State *L, lunatik_object_t *object);
```
Clears the registry entries keyed by `object->private` and by `object`, so the userdata may be
collected.

### lunatik\_stopobject
```C
void lunatik_stopobject(lua_State *L, lunatik_object_t *object);
```
Stops an object `lunatik_registerobject` anchored: clears its registry entries, as
[`lunatik_unregisterobject`](#lunatik_unregisterobject) does, and closes its private through
[`lunatik_closeprivate`](#lunatik_closeprivate). An object already stopped, whose private is
`NULL`, is left as it is, so a `stop` built on it is idempotent.

### lunatik\_thrower
```C
void lunatik_thrower(lua_State *L, int ret, undo, lunatik_object_t *object);
```
Calls `undo(L, object)`, then raises `ret` through [`lunatik_throw`](#lunatik_throw), which does not
return. Defined as a macro, which reads `ret` after `undo` has run, so `ret` must not read what `undo`
frees. Call it in a binding that anchored an object and then got an errno, from the kernel or from a
lock: `undo` goes first, since pushing the errno's name can raise for lack of memory. `undo` is one of:

* [`lunatik_stopobject`](#lunatik_stopobject), in a constructor the kernel refused: the script never
  gets the handle, and one left to the collector keeps what it holds, a reference to its runtime among
  it, until a collection that may never come. The class's `release` runs on the calling task before the
  raise, so call it where `release` may run, and `release` must take an object the kernel did not
  register.
* [`lunatik_unregisterobject`](#lunatik_unregisterobject), for a handle that holds nothing yet, which it
  leaves to the collector. It serves as well an object stored only under the key `object`, with
  [`lunatik_register`](#lunatik_register): clearing the key `object->private`, which holds no entry, does
  nothing and allocates nothing.

### lunatik\_getregistry
```C
int lunatik_getregistry(lua_State *L, const void *key);
```
Pushes the value stored in `LUA_REGISTRYINDEX` at `key` onto the Lua stack and returns
its type. Defined as a macro wrapping `lua_rawgetp`.

### lunatik\_getregistryobject
```C
lunatik_object_t *lunatik_getregistryobject(lua_State *L, const void *key);
```
Pushes the value stored in `LUA_REGISTRYINDEX` at `key` and returns it as a Lunatik object, or
`NULL` when there is none or it is no Lunatik object: a hook that reaches for the object it
registered (an `skb`, a handle) reads it through this rather than through `lunatik_toobject`,
which does not check.

### lunatik\_setflag
```C
void lunatik_setflag(lua_State *L, const void *key, bool on);
```
Stores `on` in `LUA_REGISTRYINDEX` at `key`, where a binding keeps a fact its own dispatcher sets
and its own code reads, such as a callback of this state being on the stack. The key is the
binding's own `static const char`, so one binding's callback does not answer for another's, and the
registry is one per state, so every coroutine of it reads the same slot. A dispatcher that sets the
flag outside a protected call seeds the key in its constructor, with `lunatik_seedflag`.

### lunatik\_getflag
```C
bool lunatik_getflag(lua_State *L, const void *key);
```
Returns the flag stored at `key`, `false` where nothing is stored, and leaves the stack as it found
it.

### lunatik\_seedflag
```C
void lunatik_seedflag(lua_State *L, const void *key);
```
Writes the flag back to itself, so the registry node exists without what it says changing and the
writes made at that key afterwards cannot insert. It is the write that can insert, rehash, fail to
allocate and abort the state, so a constructor calls it, where a protected call is on the stack. It
preserves the value because a constructor reached from inside the callback must leave the flag set.

### lunatik\_attach
```C
void lunatik_attach(lua_State *L, obj, field, new_fn, ...);
```
Creates a new object by calling `new_fn(L, ...)`, stores it in `LUA_REGISTRYINDEX` keyed by
the returned pointer, sets `obj->field` to the result, and pops the userdata from the stack.
A call that raises leaves `obj->field` as it was, so the field must be `NULL` before the call:
[`lunatik_detach`](#lunatik_detach) then has no object to unregister. Defined as a macro.

### lunatik\_detach
```C
void lunatik_detach(lunatik_object_t *runtime, obj, field);
```
Unregisters `obj->field` from the registry and sets `obj->field = NULL`. Safe to call when
the Lua state may already be closed (e.g., from `release` after `lunatik_stop`). It writes the
registry only on a task that holds the lock of `runtime` or runs its script's body: in a `release`
deferred to a kernel worker, since the last reference dropped in atomic context, it sets
`obj->field = NULL` alone, and the object stays in the registry until `runtime` closes. The caller
holds a reference to `runtime`, and a `release` calls it only for a class with
`LUNATIK_OPT_SINGLE`, whose object is released by its own state's task or by a deferred release.
Defined as a macro.

---

## Error Handling

### lunatik\_throw
```C
void lunatik_throw(lua_State *L, int ret);
```
Pushes the name of the errno `ret` through [`lunatik_pusherrname`](#lunatik_pusherrname) and
raises it with `lua_error`: `lunatik_throw(L, -ENOMEM)` raises `"ENOMEM"`. Used to convert
negative kernel error codes into Lua errors.

### lunatik\_unsupported
```C
int lunatik_unsupported(lua_State *L);
```
A `lua_CFunction` that raises `EOPNOTSUPP` through [`lunatik_throw`](#lunatik_throw): the entry a
binding registers in place of one the kernel it is built for lacks, so the name stays in the module
and a script that calls it learns why.

### lunatik\_pushfail
```C
int lunatik_pushfail(lua_State *L, int ret);
```
Pushes `nil` and the name of the errno `ret`, and returns 2, so a method answers an expected outcome
with `return lunatik_pushfail(L, ret)`: the value counterpart of [`lunatik_throw`](#lunatik_throw),
for the "there is none" a method answers rather than raises, as `socket:receive` answers
`nil, "EAGAIN"` for a wait that ended with nothing to read.

### lunatik\_pusherrname
```C
void lunatik_pusherrname(lua_State *L, int err);
```
Pushes the name of the errno `err`, of either sign, as a string, `"EINVAL"` for `-EINVAL`, say,
and `"unknown"` for a value with no name. The tree passes it negative, as the kernel returns it.

### lunatik\_try
```C
void lunatik_try(lua_State *L, op, ...);
```
Calls `op(...)`. If the return value is negative, calls `lunatik_throw`. Defined as a macro.

### lunatik\_tryret
```C
void lunatik_tryret(lua_State *L, ret, op, ...);
```
Like `lunatik_try`, but stores the return value in `ret` before checking. Defined as a macro.

### lunatik\_errmsg
```C
const char *lunatik_errmsg(lua_State *L);
```
Returns the error on top of the stack of `L` when it is a string, and `"error object is not a string"`
for any other value, never `NULL`. It does not convert a number: `lua_tostring` converts one in
place, which allocates, and an allocation that fails outside a protected call raises with no
handler, a `BUG()`. After a protected call or a resume fails, the error is read through it.

### LUNATIK\_ERR\_CLOSED
```C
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
#define LUNATIK_ERR_PERCPU	"not allowed in a percpu runtime"
```
The messages of the refusals this page documents. A binding that refuses one of their conditions on
its own raises the same message through them, as `thread.run` raises `LUNATIK_ERR_UNARMED` from a
script body, so a script reads one message for one condition.

---

## Table Fields

These read fields from a Lua table at stack index `idx`.

### lunatik\_checkfield
```C
void lunatik_checkfield(lua_State *L, int idx, const char *field, int type);
```
Pushes the field named `field` of the table at `idx` and raises
`bad field '<field>' (<type> expected, got <type>)` when its Lua type differs from the one given.
The field stays on the stack for the caller to read and pop.

### lunatik\_checkname
```C
const char *lunatik_checkname(lua_State *L, int ix, size_t maxlen);
```
Pushes the field `name` of the table at `ix` and returns it as a C string, a name to hand the
kernel. It raises as [`lunatik_checkfield`](#lunatik_checkfield) does when the field is not a string,
`bad field 'name' (empty)` when it is empty or starts with a NUL byte,
`bad field 'name' (contains zeros)` when it holds a NUL byte anywhere else, and
`'name' is too long` when it has more than `maxlen` bytes. The field stays on
the stack, and the string returned is valid while it does.

### lunatik\_optfield
```C
bool lunatik_optfield(lua_State *L, int idx, const char *field, int type);
```
Pushes the field named `field` of the table at `idx` and returns `true` when it holds the Lua type
given and `false` when it is nil or absent; any other type raises
`bad field '<field>' (<type> expected, got <type>)`. The field stays on the stack for the caller to
read and pop.

### lunatik\_checkfieldinteger
```C
lua_Integer lunatik_checkfieldinteger(lua_State *L, const char *field, lua_Integer min, lua_Integer max);
```
Returns the integer on top of the stack, the field named `field` that
[`lunatik_checkfield`](#lunatik_checkfield) or [`lunatik_optfield`](#lunatik_optfield) pushed as a
number, and raises `bad field '<field>' (out of bounds)` unless `min <= value <= max`. A binding
bounds with it a field it stores narrower than `lua_Integer`, which would otherwise keep the low
bits of a number past its range.

### lunatik\_optcfunction
```C
void lunatik_optcfunction(lua_State *L, int idx, const char *field, lua_CFunction default_func);
int lunatik_nop(lua_State *L);
```
Pushes the field named `field` of the table at `idx` when it is a function, and `default_func`
otherwise. `lunatik_nop` returns nothing, the default a binding passes for an optional callback.

### lunatik\_checkcallbacks
```C
void lunatik_checkcallbacks(lua_State *L, int idx, const char *const *fields);
```
Raises `bad field '<field>' (function expected, got <type>)` for each name of the NULL-terminated
`fields` the table at `idx` holds as something other than a function or nil. A constructor runs it
over the optional callbacks it documents before it acquires anything, so a callback written as a
value it would ignore at dispatch is refused where the script gave it.

### lunatik\_setinteger
```C
void lunatik_setinteger(lua_State *L, int idx, hook, field, min, max);
```
Reads a required integer field named `field` from the table at `idx` into `hook->field`.
Raises a Lua error if the field is missing or not a number, and
`bad field '<field>' (out of bounds)` unless `min <= value <= max`, through
[`lunatik_checkfieldinteger`](#lunatik_checkfieldinteger).

### lunatik\_optinteger
```C
void lunatik_optinteger(lua_State *L, int idx, priv, field, min, max, opt);
```
Reads an optional integer field named `field` from the table at `idx` into `priv->field`,
through [`lunatik_optfield`](#lunatik_optfield). Falls back to `opt` when the field is nil or
absent, and raises `bad field '<field>' (number expected, got <type>)` when it holds anything
other than a number, a numeric string included, and `bad field '<field>' (out of bounds)` unless
`min <= value <= max`, through [`lunatik_checkfieldinteger`](#lunatik_checkfieldinteger).

### lunatik\_setstring
```C
void lunatik_setstring(lua_State *L, int idx, hook, field, maxlen);
```
Reads a required string field named `field` from the table at `idx` into `hook->field`,
a buffer of `maxlen` bytes holding the string and its terminator. Raises a Lua error if
the field is missing, is not a string, or is too long.

---

## Values

### lunatik\_checkbounds
```C
void lunatik_checkbounds(lua_State *L, int idx, val, min, max);
lua_Integer lunatik_checkinteger(lua_State *L, int idx, lua_Integer min, lua_Integer max);
```
`lunatik_checkbounds` raises `out of bounds`, as an error of the argument at `idx`, unless
`min <= val <= max`; it is a macro, so `val` is any integer the caller computed from the argument.
`lunatik_checkinteger` reads the integer argument at `idx` with `luaL_checkinteger`, bounds it the
same way and returns it. A size, a length or a count that arrives from Lua is bounded with them
for what the binding can serve, and an integer that names a kernel identity, a pid, before the
cast to the kernel's type.

### lunatik\_opttimeout
```C
long lunatik_opttimeout(lua_State *L, int idx);
```
Reads the timeout a script hands a wait at `idx`, in milliseconds, and returns it in jiffies:
`MAX_SCHEDULE_TIMEOUT` for nil or none, a wait with no bound, and an integer from 0 to `INT_MAX`
converted by `msecs_to_jiffies`, whose `unsigned int` would keep the low bits of a larger one and
read a negative one as forever; any other integer raises `out of bounds`.

### lunatik\_pushexternalstring
```C
const char *lunatik_pushexternalstring(lua_State *L, char *s, size_t len);
```
Pushes the `len` bytes at `s` as a Lua string without copying them: `s` is a buffer of `len + 1`
bytes from [`lunatik_malloc`](#lunatik_malloc), whose last byte it sets to `'\0'`, and Lua owns
it from the call on, freeing it with the state's allocator, also when the push raises
`not enough memory`. Returns the string's contents.

### lunatik\_pushoptinteger
```C
void lunatik_pushoptinteger(lua_State *L, cond, val);
```
Pushes the integer `val` when `cond` holds, and `nil` otherwise; `val` is evaluated only when
`cond` holds, so it may read through what `cond` tests. Defined as a macro.

### lunatik\_value\_t
```C
typedef struct lunatik_value_s {
	int type;
	union {
		int boolean;
		lua_Integer integer;
		lunatik_object_t *object;
	};
} lunatik_value_t;

void lunatik_checkvalue(lua_State *L, int ix, lunatik_value_t *value);
void lunatik_pushvalue(lua_State *L, lunatik_value_t *value);
bool lunatik_isuserdata(lunatik_value_t *value);
```
A Lua value that can cross runtimes: `nil`, a boolean, an integer, or a Lunatik object, as an
`rcu.table` stores it. `lunatik_checkvalue` reads the value at `ix` into `value`, taking no
reference on an object, and raises `unsupported type` for any other type and
`cannot share SINGLE object` for a `LUNATIK_OPT_SINGLE` object. `lunatik_pushvalue` pushes
`value`, handing the reference the caller holds on its object to the new userdata; when the push
raises, it drops that reference first. `lunatik_isuserdata` tells a value that holds an object, and
is a macro.

---

## Module Definition

### LUNATIK\_OPENER
```C
#define LUNATIK_OPENER(libname)
```
Declares `int luaopen_<libname>(lua_State *L)`, the opener
[`LUNATIK_NEWLIB`](#lunatik_newlib) defines, for code that names it ahead of its definition; with
a body, it defines an opener written by hand, whose declaration is `LUNATIK_OPENER(foo);` ahead
of it.

### LUNATIK\_CLASSES
```C
#define LUNATIK_CLASSES(name, ...)
```
Declares a `static const lunatik_class_t *` array of class pointers with an
implicit trailing `NULL` sentinel. The array is named `lua<name>_classes` —
the same token used in `LUNATIK_NEWLIB(<name>, ..., lua<name>_classes, ...)`,
so both macros compose without the author naming the array explicitly.

- `name`: module name suffix; must match the `libname` of the companion
  `LUNATIK_NEWLIB` call.
- `...`: one or more `const lunatik_class_t *` pointers. The macro appends
  the terminator, so authors must **not** include a trailing `NULL`.

A module may list classes with different execution contexts (e.g. a HARDIRQ
class alongside a process-context class) in the same array; see the note
under [`LUNATIK_NEWLIB`](#lunatik_newlib) for how context enforcement is
handled at object creation.

#### When to use

Prefer `LUNATIK_CLASSES` for the common case of a fixed class list: it
removes boilerplate, enforces the `static const` qualifiers, and makes
forgetting the `NULL` sentinel impossible.

Write the array out by hand when any item is guarded by a preprocessor
directive — `#if`/`#endif` inside a macro argument list is undefined
behavior in C99 (§6.10.3/11), so the helper cannot express conditional
inclusion:

```C
static const lunatik_class_t *luafoo_classes[] = {
	&luafoo_class,
#if (LINUX_VERSION_CODE < KERNEL_VERSION(6, 15, 0))
	&luafoo_legacy_class,
#endif
	NULL
};
LUNATIK_NEWLIB(foo, luafoo_lib, luafoo_classes);
```

The naming convention (`lua<libname>_classes`) is a convention of the helper,
not a requirement of `LUNATIK_NEWLIB`: any NULL-terminated array works.

### LUNATIK\_NEWLIB
```C
#define LUNATIK_NEWLIB(libname, funcs, classes)
```
Defines and exports the `luaopen_<libname>` entry point using `EXPORT_SYMBOL_GPL`.

- `funcs`: `luaL_Reg[]` of Lua-callable functions (the module table).
- `classes`: NULL-terminated `const lunatik_class_t **` array declared with
  `LUNATIK_CLASSES`, or `NULL` if the module defines no object type.

When `classes != NULL`, `LUNATIK_NEWLIB` registers the metatable(s) for every
class in the array through [`lunatik_require`](#lunatik_require).

Metatable registration is context-agnostic: a module may expose classes of
different execution contexts (e.g. a HARDIRQ class alongside a process-context
class) and `luaopen_<libname>` succeeds in any runtime. Context enforcement
happens later, at object creation time — `lunatik_newobject` rejects a
process-context class in an IRQ runtime, and each constructor should call
[`lunatik_checkruntime`](#lunatik_checkruntime) to reject exact mismatches
(e.g. a SOFTIRQ class in a HARDIRQ runtime). This lets a single module serve
runtimes of different contexts: each runtime sees every class registered, but
can only instantiate the ones whose context matches its own.

#### Example — single class
```C
static const luaL_Reg luafoo_lib[] = {
	{"new", luafoo_new},
	{NULL, NULL},
};

LUNATIK_CLASSES(foo, &luafoo_class);
LUNATIK_NEWLIB(foo, luafoo_lib, luafoo_classes);
```

#### Example — multiple classes, different contexts
```C
static const lunatik_class_t luafoo_process_class = {
	.name = "foo", .methods = luafoo_mt, .release = luafoo_release,
	.opt = LUNATIK_OPT_SINGLE, .owner = THIS_MODULE,
};

static const lunatik_class_t luafoo_hardirq_class = {
	.name = "foo", .methods = luafoo_mt, .release = luafoo_release,
	.opt = LUNATIK_OPT_HARDIRQ | LUNATIK_OPT_SINGLE, .owner = THIS_MODULE,
};

LUNATIK_CLASSES(foo, &luafoo_process_class, &luafoo_hardirq_class);
LUNATIK_NEWLIB(foo, luafoo_lib, luafoo_classes);
```

`require("foo")` succeeds in any runtime — both metatables are registered.
Each class can only be instantiated from a runtime whose context matches
its `opt`; the constructor enforces this via
[`lunatik_checkruntime`](#lunatik_checkruntime).

### LUNATIK\_RELEASE
```C
#define LUNATIK_VERSION_MAJOR_N	<major>
#define LUNATIK_VERSION_MINOR_N	<minor>
#define LUNATIK_VERSION_NUM	(LUNATIK_VERSION_MAJOR_N * 100 + LUNATIK_VERSION_MINOR_N)

#define LUNATIK_RELEASE	"<major>.<minor>"
#define LUNATIK_VERSION	"Lunatik " LUNATIK_RELEASE
```
`LUNATIK_VERSION_NUM` is the release as a number a binding tests with `#if`, `500` for 5.0; 4.4
and earlier do not define it, and the kernel builds with `-Wundef`, so a binding that also builds
there tests `defined(LUNATIK_VERSION_NUM)` first.

`LUNATIK_RELEASE` is the release, spelled as a module version takes it, and `LUNATIK_VERSION` the
string a script reads as `_LUNATIK_VERSION` and `lunatik -V` prints. A module declares
`MODULE_VERSION(LUNATIK_RELEASE)` beside its license: modpost writes the `srcversion` that
`lunatik reload` compares only for a module that declares a version, unless the kernel sets
`CONFIG_MODULE_SRCVERSION_ALL`.

### Writing a binding
A kernel module exposing a Lua library `foo` whose objects count: the private structure, its
checker, a method table carrying `__gc` and `__close`, the class, a constructor, and the module's
entry points. `lib/luaskel.c`, the template to copy to `lib/lua<name>.c`, carries the same shape
with a `release`.
```C
#include <linux/module.h>

#include <lunatik.h>

typedef struct luafoo_s {
	lua_Integer count;
} luafoo_t;

static const lunatik_class_t luafoo_class;

LUNATIK_PRIVATECHECKER(luafoo_check, luafoo_t *, &luafoo_class);

static int luafoo_inc(lua_State *L)
{
	luafoo_t *foo = luafoo_check(L, 1);

	lua_pushinteger(L, ++foo->count);
	return 1;
}

static const luaL_Reg luafoo_mt[] = {
	{"__gc", lunatik_deleteobject},
	{"__close", lunatik_closeobject},
	{"close", lunatik_closeobject},
	{"inc", luafoo_inc},
	{NULL, NULL}
};

static const lunatik_class_t luafoo_class = {
	.name = "foo",
	.methods = luafoo_mt,
	.opt = LUNATIK_OPT_MONITOR,
	.owner = THIS_MODULE,
};

static int luafoo_new(lua_State *L)
{
	lunatik_newobject(L, &luafoo_class, sizeof(luafoo_t), LUNATIK_OPT_NONE);
	return 1; /* object */
}

static const luaL_Reg luafoo_lib[] = {
	{"new", luafoo_new},
	{NULL, NULL}
};

LUNATIK_CLASSES(foo, &luafoo_class);
LUNATIK_NEWLIB(foo, luafoo_lib, luafoo_classes);

static int __init luafoo_init(void)
{
	return 0;
}

static void __exit luafoo_exit(void)
{
}

module_init(luafoo_init);
module_exit(luafoo_exit);
MODULE_LICENSE("Dual MIT/GPL");
MODULE_VERSION(LUNATIK_RELEASE);
MODULE_DESCRIPTION("Lunatik foo binding");
```
A script then runs `local foo = require("foo")` and `foo.new():inc()`.

### Building out of tree
A binding kept outside this tree builds against a Lunatik tree that `make` built for the running
kernel: its headers, and its `Module.symvers`, which lists what `lunatik.ko` and the modules of
`lib/` export and which modpost reads to resolve the binding's calls. The binding's `Kbuild` names
the directories of the headers and defines `_KERNEL`, which configures the Lua headers for the
kernel, and `_LUNATIK`, which has them include Lunatik's own configuration, `lunatik_conf.h`:
```Makefile
obj-m += luafoo.o
ccflags-y += -D_KERNEL -D_LUNATIK -I$(LUNATIK) -I$(LUNATIK)/lua -I$(LUNATIK)/include
```
and its build names that tree as `LUNATIK` and hands its symbols to modpost:
```sh
make -C /lib/modules/$(uname -r)/build M=$PWD LUNATIK=$HOME/lunatik \
	KBUILD_EXTRA_SYMBOLS=$HOME/lunatik/Module.symvers modules
```
`require("foo")` finds the binding once its module is loaded, by `insmod luafoo.ko` after
`lunatik.ko` and the modules of `lib/` it calls, or by `modprobe luafoo` once it is installed
under `/lib/modules/$(uname -r)`: the searcher looks `luaopen_foo` up among the symbols the loaded
modules export, and `lunatik load` loads only the tree's own modules. A binding that registers a
kfunc needs the running kernel's BTF at build time, which the tree's `sudo make btf_install` copies
where the build reads it; without it the module loads with its kfunc unregistered, logging
`missing module BTF, cannot register kfunc` (`kfuncs` on v6.8 and earlier), and an eBPF program that
calls the kfunc fails to load.

---

## Memory

### lunatik\_malloc
```C
void *lunatik_malloc(lua_State *L, size_t size);
```
Allocates `size` bytes using the Lua allocator. Returns `NULL` on failure. The allocator asks for
the runtime's `gfp`, [`lunatik_gfp`](#lunatik_gfp), through [`lunatik_maskgfp`](#lunatik_maskgfp)
and without an allocation warning; with `GFP_KERNEL`, a block larger than a page may come from
`vmalloc`. Free it with `lunatik_free`, never `kfree`.

### lunatik\_realloc
```C
void *lunatik_realloc(lua_State *L, void *ptr, size_t osize, size_t nsize);
```
Reallocates `ptr`, currently `osize` bytes long, to `nsize` bytes using the Lua
allocator. Returns `NULL` when `nsize` is zero, which frees `ptr`, and when the
allocation fails, leaving `ptr` allocated; the exception is a shrink whose
allocation fails, which returns `ptr` itself, still `osize` bytes long. When
`ptr` is `NULL`, `osize` is not read as a size: either `0` or a type tag is
accepted.

### lunatik\_free
```C
void lunatik_free(const void *ptr);
size_t lunatik_blocksize(size_t size);
```
Frees memory allocated by `lunatik_malloc` or `lunatik_realloc`, at once, as `kvfree` does, unless
the block came from `vmalloc` and [`lunatik_isatomic`](#lunatik_isatomic) holds, where `vfree` may
sleep and, in NMI, BUGs, or, from 7.0 on, the block is freed under the marker
[`lunatik_isrunqueue`](#lunatik_isrunqueue) reads, where `kfree` can wake kswapd and that wakeup
takes a runqueue lock. Such a block is freed on a kernel worker, its first bytes holding the
`lunatik_defer_t` the core queues it by, which a `vmalloc`'d block, past a page, has room for, and
from 7.0 on a block of `lunatik_malloc` whatever its size. `lunatik_realloc` frees the same way, at
size zero and when it moves a block; under the marker, from 7.0 on, it moves every block it resizes,
since `krealloc` would `kfree` the one it moves.

A block a binding allocates itself, with `kmalloc`, and frees here or hands
[`lunatik_pushexternalstring`](#lunatik_pushexternalstring) needs that room too: it is allocated
with `lunatik_blocksize(size)` bytes, from 7.0 on `size` or `sizeof(lunatik_defer_t)` when that is
more, and `size` before. Defined as a macro.

### lunatik\_checkalloc
```C
void *lunatik_checkalloc(lua_State *L, size_t size);
void *lunatik_checkzalloc(lua_State *L, size_t size);
void *lunatik_checknull(lua_State *L, void *ptr);
int lunatik_enomem(lua_State *L);
```
Raise `not enough memory` instead of returning `NULL`: `lunatik_checkalloc` is
`lunatik_malloc`, `lunatik_checkzalloc` the same zeroed, and `lunatik_checknull` returns `ptr`,
raising when it is `NULL`. `lunatik_enomem` raises the error itself.

### lunatik\_gfp
```C
gfp_t lunatik_gfp(lunatik_object_t *object);
```
Returns the `gfp_t` `object` allocates with: `GFP_ATOMIC` for a SOFTIRQ or HARDIRQ object and
`GFP_KERNEL` otherwise. A runtime's is its allocator's, `GFP_KERNEL` while its script body runs
and the object's while it calls a monitored method.
A binding that allocates outside the Lua allocator passes `lunatik_gfp(lunatik_toruntime(L))`.
Defined as a macro.

### lunatik\_maskgfp
```C
gfp_t lunatik_maskgfp(gfp_t gfp);
```
Returns `gfp` without `__GFP_KSWAPD_RECLAIM` and with `__GFP_NOWARN` where
[`lunatik_isrunqueue`](#lunatik_isrunqueue) holds, and `gfp` itself elsewhere: an scx callback holds
its CPU's runqueue lock, which a wakeup from there can take again, and an allocation wakes kswapd
when memory runs low and, when it fails with a warning, a task waiting for the console. Under memory
pressure the allocation then fails without a log line rather than wake either, as the kernel's own
`alloc_pages_nolock` asks for a caller in any context; on 6.18 to 7.1, where the slab allocator
takes flags with neither reclaim bit for `kmalloc_nolock`'s, it also fails where a lock of the slab
or the page allocator is held, and a new slab draws on no reserve of `__GFP_HIGH`'s. A binding that
allocates outside the Lua allocator, on a path an scx callback reaches, passes its flags through it.
The slab allocator still wakes kswapd on three paths that read none of these flags: on 7.0 and
later, a free that finds its CPU's cache of freed objects full, which
[`lunatik_free`](#lunatik_free) puts off under the marker, on 6.13 to 6.17 booted with
`slab_strict_numa`, an allocation's first try on the node of the task's memory policy, and up to
6.16, before 6.12.46 and 6.16.6 in their series, booted with `slub_debug`'s user tracking, an
allocation or a free whose stack it saves. Defined as a macro.

---

## Symbols

### lunatik\_lookup
```C
void *lunatik_lookup(const char *symbol);
```
Returns the address of the kernel symbol named `symbol`, or `NULL` when kallsyms does not carry
it. Never sleeps, so it is callable from any context, a softirq or hardirq handler included:
`kallsyms_lookup_name`, which the kernel does not export, is resolved through a kprobe once,
while `lunatik.ko` loads. Each call searches the kernel's symbol table, so a handler resolves a
name once and keeps the address rather than asking per event. Every lookup answers `NULL` when
that resolution fails, as it does without `CONFIG_KPROBES` or `CONFIG_KALLSYMS`.

A binding calls a function at that address inside `lunatik_cfi_call` of `lunatik_cfi.h`, from a
function marked `__nocfi` and followed by `ANNOTATE_NOCFI_SYM` of its name, as `luaprobe_dump` of
`lib/luaprobe.c` calls `show_regs`: an x86_64 kernel built with IBT seals at boot a function nothing in
it calls through a pointer, and any other indirect call to one can take the machine down. Nothing
inside `lunatik_cfi_call` may raise, since a raise leaves interrupts and IBT off on that CPU, or
sleep, since interrupts are off there.

---

## luacrypto

`lib/luacrypto.h` is shared by the files `luacrypto.ko` is built from, a file per class of the
`crypto` module and the one that opens it, and the module exports none of it: no other module links
`luacrypto_newbuffer` or a class. `crypto.shash` and `crypto.skcipher` are softirq classes: their
constructors call [`lunatik_checkhardirq`](#lunatik_checkhardirq) and
[`lunatik_checkarmed`](#lunatik_checkarmed) before they allocate the transform, which may sleep, and
their checkers call [`lunatik_checkirqs`](#lunatik_checkirqs), since arm64's AES setkey and ciphers
enter NEON unguarded, a `BUG` with IRQs off. Their methods run under a spinlock and allocate with
`GFP_ATOMIC` in any runtime. The other classes are process-context ones, so their constructors run
in a process runtime, where the kernel's crypto allocations may sleep.

### luacrypto\_ctx\_t
```C
typedef struct luacrypto_ctx_s {
	void *tfm;
	void *request;
	u8 *iv;
} luacrypto_ctx_t;
```
The private of a class whose operations take a request and an IV, `crypto.skcipher`, `crypto.aead`,
`crypto.comp` and `crypto.kpp`, whose IV is `NULL` and whose constructors are written by hand, comp's because it
admits an asynchronous implementation and kpp's because it sets the private key: the transform, its request and
its IV, `NULL` for a cipher that takes none. They are
allocated once, when the object is created, so an operation allocates only what it returns.

### LUACRYPTO\_NEWCTX
```C
#define LUACRYPTO_NEWCTX(name, T, alloc, class, ...)
void luacrypto_initctx(lua_State *L, luacrypto_ctx_t *ctx, void *request, unsigned int ivsize);
```
Defines `int luacrypto_<name>_new(lua_State *L)`, the constructor of `class` a script calls with the
algorithm's name at index `1`. `LUACRYPTO_NEWCTX` is for a class whose private is a `luacrypto_ctx_t`: it
runs the statements its optional `...` gives, with `L` in scope, before it reads the name, then
allocates the transform with `alloc(algname, 0, CRYPTO_ALG_ASYNC)`, which passes over an asynchronous
implementation, then hands `luacrypto_initctx` the request `<name>_request_alloc` allocates with the
runtime's `gfp` and the transform's `crypto_<name>_ivsize`. `luacrypto_initctx` stores the request and
allocates the IV with [`lunatik_malloc`](#lunatik_malloc), none for a size of `0`, and raises
`not enough memory` when either is missing. The constructors raise the errno name the transform's
allocation fails with, `ENOENT` for an algorithm the kernel does not have, what `luaL_checkstring`
raises and what [`lunatik_newobject`](#lunatik_newobject) raises; the object's release frees what was
allocated before the raise.

### LUACRYPTO\_RELEASER
```C
#define LUACRYPTO_RELEASER(name, obj_free)
#define LUACRYPTO_RELEASERCTX(name, request_free, tfm_free)
```
Define `static void luacrypto_<name>_release(void *private)`, the `release` of a class:
`LUACRYPTO_RELEASER` for one whose private is the transform, which it passes to `obj_free`, and
`LUACRYPTO_RELEASERCTX` for one whose private is a `luacrypto_ctx_t`, whose request it frees with
`request_free` and its IV with [`lunatik_free`](#lunatik_free) before it passes the transform
to `tfm_free`. Each frees only what is set, so it runs on the private of a constructor that raised.

### LUACRYPTO\_CHECKER
```C
#define LUACRYPTO_CHECKER(name, T, ...)
```
Defines, with [`LUNATIK_PRIVATECHECKER`](#lunatik_privatechecker), the checker
`luacrypto_<name>_checkctx`, which returns the `luacrypto_ctx_t *` of an object of
`luacrypto_<name>_class` at `ix`, and `luacrypto_<name>_check`, which returns its transform as a
`T *`. The optional `...` are the checker's further statements, as `LUNATIK_PRIVATECHECKER`'s are.
They raise what the checker raises, `closed object` included.

### LUACRYPTO\_ALGNAME
```C
#define LUACRYPTO_ALGNAME(name, tfm)
```
Defines `static int luacrypto_<name>_algname(lua_State *L)`, the `algname` method of a class: it
takes the object at index 1 with `luacrypto_<name>_check(L, 1)` as `private` and pushes the name of
the algorithm `tfm` was allocated with, `tfm` being an expression over `private` that gives the
`struct crypto_tfm *`, as `crypto_shash_tfm(private->tfm)` does for `crypto.shash`. It raises what
the checker raises.

### luacrypto\_checkiv
```C
u8 *luacrypto_checkiv(lua_State *L, int idx, u8 *iv, size_t expected);
```
Copies the IV a script passes at `idx` into `iv`, a buffer of `expected` bytes, the context's, and
returns it, or `NULL` for a cipher whose IV size is `0`. Raises `EINVAL` when the string's length is
not `expected`, and what `luaL_checklstring` raises.

### luacrypto\_newbuffer
```C
char *luacrypto_newbuffer(lua_State *L, size_t size);
```
Allocates the `size` bytes an operation reads its input from and writes its output to, with
`kmalloc`, since a scatterlist maps linear memory, and the runtime's `gfp`, which a method of a
softirq class finds `GFP_ATOMIC`, raising
`not enough memory` when they cannot be had, as past `KMALLOC_MAX_SIZE`. The caller frees it with
[`lunatik_free`](#lunatik_free) or hands it to
[`lunatik_pushexternalstring`](#lunatik_pushexternalstring), which frees it with the state's
allocator, which is why it asks `kmalloc` for [`lunatik_blocksize`](#lunatik_free)`(size)` bytes.

### luacrypto\_pushbuffer
```C
int luacrypto_pushbuffer(lua_State *L, char *buffer, int ret, int outcome, size_t offset, size_t len);
```
Answers a request that wrote its result at `offset` into `buffer`, a
[`luacrypto_newbuffer`](#luacrypto_newbuffer) of at least `offset + len + 1` bytes, from `ret`, what the
kernel returned for it: moves the `len` bytes at `offset` to the buffer's start, as the result of
`crypto.aead`, which follows its associated data, needs, pushes them as a string with
[`lunatik_pushexternalstring`](#lunatik_pushexternalstring), which then owns the buffer, and returns `1`.
For a negative `ret` it frees the buffer with [`lunatik_free`](#lunatik_free), having moved nothing, and
raises the errno's name, or, where `ret` is `outcome`, the errno a script reads as an outcome, as
`crypto.aead`'s `EBADMSG` and `crypto.kpp`'s `EINVAL` are, pushes nil and its name with
[`lunatik_pushfail`](#lunatik_pushfail) and returns `2`; an `outcome` of `0` names none.

### LUACRYPTO\_DECLARE
```C
#define LUACRYPTO_DECLARE(name)
```
Declares `extern const lunatik_class_t luacrypto_<name>_class` and `int luacrypto_<name>_new(lua_State *L)`,
the class and the constructor of `crypto.<name>`, as `luacrypto.h` does for `shash`, `skcipher`, `aead`,
`rng`, `sig`, `kpp` and `comp`, which `luacrypto_core.c` opens as the `crypto` module; the module's reference
says what each constructor raises. Every class but kpp is defined where the option that builds the API its
file links is reachable, `CONFIG_CRYPTO_HASH2` for `shash`, `CONFIG_CRYPTO_SKCIPHER2` for `skcipher`,
`CONFIG_CRYPTO_AEAD2` for `aead`, `CONFIG_CRYPTO_RNG2` for `rng`, `CONFIG_CRYPTO_SIG2` for `sig` and
`CONFIG_CRYPTO_ACOMP2` for `comp`, and where it is not its file defines the constructor alone, with
`LUACRYPTO_UNSUPPORTED`; `crypto.kpp` is declared where `CONFIG_CRYPTO_ECDH` is reachable, since
`luacrypto_kpp.c` links `crypto_ecdh_encode_key` from it.

### LUACRYPTO\_UNSUPPORTED
```C
#define LUACRYPTO_UNSUPPORTED(name)
```
Defines `int luacrypto_<name>_new(lua_State *L)`, which raises `EOPNOTSUPP` through
[`lunatik_unsupported`](#lunatik_unsupported): the constructor of a class the kernel builds no API for,
so `crypto.<name>` exists on every kernel and its file never compiles to nothing.

---

## luadata

`lib/luadata.h` is the C side of the `data` module, `luadata.ko`. A data object is a view of
memory, and a binding hands a callback the memory it runs for as one it points there while the
callback runs, as `xdp` does with a packet. The class is `LUNATIK_OPT_SOFTIRQ`, so any runtime
creates one, and its lock is a spinlock.

### LUADATA\_OPT\_NONE
```C
#define	LUADATA_OPT_NONE	0x00
#define	LUADATA_OPT_READONLY	0x01
#define	LUADATA_OPT_FREE	0x02
#define	LUADATA_OPT_KEEP	0x80
```
The flags of a data object, which [`luadata_reset`](#luadata_reset) sets. With
`LUADATA_OPT_READONLY`, a write and a `resize` raise `read only`. `LUADATA_OPT_FREE` makes the
memory the object's own, from [`lunatik_malloc`](#lunatik_malloc): its release frees it with
[`lunatik_free`](#lunatik_free), `resize` reallocates it, and `luadata_reset` refuses the object;
`data.new` sets it, and without it `resize` raises `cannot resize external memory`.
`LUADATA_OPT_KEEP`, passed to `luadata_reset` in place of the flags, keeps the object's.

### luadata\_new
```C
lunatik_object_t *luadata_new(lua_State *L, lunatik_opt_t opt);
```
Creates a data object of no size, viewing nothing, with `opt` added to its class's flags, pushes its
userdata and returns it. It calls [`lunatik_require`](#lunatik_require) first, so it runs in a state
whose script never required `data`. Raises `not enough memory`. The userdata holds the object's one
reference, which its `__gc` drops: a binding that keeps the object past the userdata anchors it in
the registry, as [`lunatik_attach`](#lunatik_attach) does, or takes a reference of its own, as
[`luakfunc_attach`](#luakfunc_attach) does. The bindings create the view they hand a callback
with `LUNATIK_OPT_SINGLE`, so it stays in the runtime the callback runs on.

### luadata\_reset
```C
int luadata_reset(lunatik_object_t *object, void *ptr, size_t size, uint8_t opt);
int luadata_clear(lunatik_object_t *object);
void luadata_close(lunatik_object_t *object);
```
`luadata_reset` points `object` at the `size` bytes at `ptr` with the flags `opt`, or with its own
for `LUADATA_OPT_KEEP`, and returns `0`; it returns `-1`, leaving the object as it was, for one that
owns its memory, `LUADATA_OPT_FREE`. The object views `ptr`, and owns it only for that flag: the
caller keeps the memory valid until it resets or clears the object, which a script may keep past
the callback. `luadata_clear` points it at nothing, keeping its flags, so every access raises
`out of bounds`, and returns what `luadata_reset` returns; it is a macro, and a binding clears a
view once its callback returns. `luadata_close` clears it and drops a reference the caller holds,
as a binding's `release` does for a view it keeps, through [`lunatik_putobject`](#lunatik_putobject).
They take the object's lock, a spinlock, so a handler calls them in any context, but not under that
lock, which a method of a monitored data object holds.

### luadata\_checkreadonly
```C
lunatik_object_t *luadata_checkreadonly(lua_State *L, int ix, const void **ptr, size_t *size);
```
Checks that `ix` is a data object that owns its memory, `LUADATA_OPT_FREE`, makes it
`LUADATA_OPT_READONLY` for good, and returns the object with its memory in `ptr` and its size in
`size`, read under its lock after the flag is set: a write and a `resize` raise `read only` from
then on, so the memory stays as the caller read it while the object lives. Raises for a value that
is not a data object, and `external memory` for one that views memory it does not own. It takes the
object's lock, a spinlock, so it runs in any context, but not under that lock. The object is the
caller's to borrow from the stack: one that keeps the memory past the call takes a reference of its
own, as `set.fromdata` does with [`lunatik_getobject`](#lunatik_getobject).

---

## luakfunc

`lib/luakfunc.h` is the frame of a binding that an eBPF program calls through a kfunc, as `xdp`,
`tc` and `scx` are: the program names a runtime by its script, and the kfunc runs there the callback
that script attached. Everything in it is static, so each module that includes it has a copy of its
own, its two variables included. The kfunc runs where the program runs, in softirq for `xdp` and
`tc` and inside the scheduler for `scx`, so it dispatches only to a softirq or hardirq runtime and
nothing on its path sleeps.

### luakfunc\_err
```C
void luakfunc_err(const char *fmt, ...);
```
Logs as `pr_err_ratelimited` does, through [`lunatik_printk`](#lunatik_printk), so an `scx`
dispatch, which holds its CPU's runqueue lock, writes its line deferred. Every log an `scx` dispatch
reaches goes through it. Defined as a macro.

### luakfunc\_getruntimes
```C
static lunatik_object_t *luakfunc_runtimes = NULL;

lunatik_object_t *luakfunc_getruntimes(void);
```
Returns `_ENV.runtimes`, the `rcu.table` of [`lunatik_env`](#lunatik_env) where `lunatik run`
stores each runtime under its script's name, or `NULL` while `lunatik_env` or that entry is
missing. The first call that finds it keeps it in `luakfunc_runtimes`, with the reference
[`luarcu_getobject`](#luarcu_getvalue) took, and the later ones return it from there;
[`LUAKFUNC_EXIT`](#luakfunc_newlib) drops it as the module unloads. It takes no lock.

### luakfunc\_lookupruntime
```C
lunatik_object_t *luakfunc_lookupruntime(char *key, size_t key_sz);
```
Returns the runtime `_ENV.runtimes` holds under `key`, the script's name as the kfunc's caller
passes it, `key_sz` bytes with the terminator, holding a reference the caller drops with
[`lunatik_putobject`](#lunatik_putobject). It writes the terminator at `key[key_sz - 1]` first, so
`key` is writable. Returns `NULL` for a `key_sz` of `0`, which the verifier allows; for a `NULL`
`key`, which it allows up to v6.19; for a missing `_ENV.runtimes`, logging
`couldn't find _ENV.runtimes`; for a key no runtime is stored under; and for a process-context
runtime, whose lock is a mutex, logging `'<key>' is a process-context runtime, not dispatched`,
both through [`luakfunc_err`](#luakfunc_err).

### luakfunc\_findctx
```C
static const char luakfunc_env_key;

void *luakfunc_findctx(lua_State *L);
void *luakfunc_getctx(lua_State *L);
```
Return the private of the context object [`luakfunc_bind`](#luakfunc_bind) stored in `L`'s registry
at `&luakfunc_env_key`, a key of each module that includes the header, so two kfunc bindings in one
runtime keep a context each. They leave the object's userdata on the stack, where a handler's
[`luakfunc_invoke`](#luakfunc_invoke) passes a copy of it to the callback and `detach`'s
[`luakfunc_unbind`](#luakfunc_bind) pops it. With no callback attached they leave the stack as
they found it and return `NULL`, and `luakfunc_getctx`, the handler's, logs
`no callback attached (cpu <n>)` through [`luakfunc_err`](#luakfunc_err).

### luakfunc\_invoke
```C
int luakfunc_invoke(lua_State *L, int cb, int nresults);
int luakfunc_action(lua_State *L, int cb, lua_Integer min, lua_Integer max);
```
`luakfunc_invoke` calls the callback `luakfunc_bind` referenced at `cb`, with a copy of the value on
top of the stack, the context `luakfunc_getctx` left there, as its argument, and returns `0` with
`nresults` results on the stack; when the callback raises, it logs the error
[`lunatik_errmsg`](#lunatik_errmsg) reads through [`luakfunc_err`](#luakfunc_err), pops it and
returns `-1`. The context stays below the call, so the collector keeps it, its private included,
until [`lunatik_handle`](#lunatik_handle) restores the stack after the handler, whatever the callback did
with its argument or with `detach`. The call is protected and nothing before it raises, so a handler
calls it outside a protected call of its own.
`luakfunc_action` invokes the callback for one result, a verdict, and returns it when it is an
integer from `min` to `max`; it returns `-1` for a raise or nil, and for any other result, which it
logs as `invalid action`.

### luakfunc\_attach
```C
void luakfunc_attach(lua_State *L, obj, field, new_fn, ...);
void luakfunc_detach(lua_State *L, obj, field);
```
`luakfunc_attach` is [`lunatik_attach`](#lunatik_attach) taking a reference `obj` keeps: it sets
`obj->field` to `new_fn(L, ...)`, takes the reference, stores the userdata in the registry keyed by
the object and pops it, so the object stays until `obj`'s `release` closes it, as
[`luadata_close`](#luadata_reset) does, whichever userdata the collector frees first.
`luakfunc_detach` removes the registry entry alone and leaves `obj->field` and the reference to that
`release`. Defined as macros.

### luakfunc\_bind
```C
void luakfunc_bind(lua_State *L, int ix, int *cb);
void luakfunc_unbind(lua_State *L, int *cb);
```
`luakfunc_bind` references the callback at `ix` in the registry into `*cb`, and stores the userdata
on top of the stack, the context object `attach` created, at `&luakfunc_env_key`, popping it. It
may raise `not enough memory`, so it runs where `attach` does, from the script. `luakfunc_unbind`
drops the callback's reference, sets `*cb` to `LUA_NOREF`, removes the context's entry and pops the
userdata [`luakfunc_findctx`](#luakfunc_findctx) left on the stack, so it follows a
`luakfunc_findctx` that found a context.

### LUAKFUNC\_RUN
```C
#define LUAKFUNC_RUN(key, key_sz, handler, ret, ctxp)
```
The body of a kfunc: it looks the runtime up with
[`luakfunc_lookupruntime`](#luakfunc_lookupruntime), runs `handler(L, ctxp)` on it through
[`lunatik_run`](#lunatik_run) and drops the runtime. `ret` takes what the handler returned, or `-1`
for a negative value, the `-ENXIO` and `-EDEADLK` of `lunatik_run` included, and keeps its value
when no runtime is found, so the kfunc sets it to its answer for none first.

### LUAKFUNC\_START
```C
#define LUAKFUNC_START()
#define LUAKFUNC_END()
#define LUAKFUNC_BTF_SET_START(name)
#define LUAKFUNC_BTF_SET_END(name)
#define LUAKFUNC_DEFINE_SET(subsys, kfunc)
```
`LUAKFUNC_START` and `LUAKFUNC_END` enclose the definitions of the module's kfuncs, which no header
declares: `__bpf_kfunc_start_defs` and `__bpf_kfunc_end_defs` from v6.7, pragmas that silence
`-Wmissing-prototypes` before. `LUAKFUNC_DEFINE_SET`, written after them, defines the BTF set
`bpf_lua<subsys>_set` of the one `kfunc`, enclosed in `LUAKFUNC_BTF_SET_START` and
`LUAKFUNC_BTF_SET_END`, which are `BTF_KFUNCS_START` and `BTF_KFUNCS_END` from v6.9 and
`BTF_SET8_START` and `BTF_SET8_END` before, and the `struct btf_kfunc_id_set`
`bpf_lua<subsys>_kfunc_set` that registers it, owned by `THIS_MODULE`.

### LUAKFUNC\_NEWLIB
```C
#define LUAKFUNC_NEWLIB(subsys, lib, class)
#define LUAKFUNC_INIT(subsys, prog_type)
#define LUAKFUNC_EXIT(subsys)
```
`LUAKFUNC_NEWLIB` is [`LUNATIK_CLASSES`](#lunatik_classes) and
[`LUNATIK_NEWLIB`](#lunatik_newlib) for a library of the one class `class` points to.
`LUAKFUNC_INIT` defines `lua<subsys>_init`, which registers `bpf_lua<subsys>_kfunc_set` for the
programs of `prog_type` with `register_btf_kfunc_id_set` and returns what it returns: a module whose
BTF is missing loads with its kfunc unregistered, as [Building out of tree](#building-out-of-tree)
says. `LUAKFUNC_EXIT` defines `lua<subsys>_exit`, which drops the `_ENV.runtimes` that
[`luakfunc_getruntimes`](#luakfunc_getruntimes) kept. The module passes them to `module_init` and
`module_exit`.

---

## lualinux

`lib/lualinux.h` is shared by the `linux` and `socket` modules. Its one function is `static inline`,
so a module that includes it depends on no other.

### lualinux\_getnetbypid
```C
struct net *lualinux_getnetbypid(pid_t pid);
```
Returns the network namespace of the task whose pid is `pid` in the initial pid namespace, holding a
reference the caller drops with `put_net`, and `ERR_PTR(-ESRCH)` when no task has that pid or the
task is exiting, with no namespaces left. It takes `task_lock`, a spinlock that leaves interrupts
and bottom halves on, so it is called in process context alone, as `linux.netns` is behind
[`lunatik_checkarmed`](#lunatik_checkarmed).

---

## luarcu

`lib/luarcu.h` is the C side of the `rcu` module, `luarcu.ko`, whose `rcu.table` any runtime may
share, as every one shares [`lunatik_env`](#lunatik_env). It includes nothing, so `lunatik.h` comes
before it.

### LUARCU\_DEFAULT\_SIZE
```C
#define LUARCU_DEFAULT_SIZE	(256)
#define LUARCU_MAXSIZE		(rounddown_pow_of_two(SIZE_MAX / sizeof(struct hlist_head)))
#define LUARCU_MAXKEY		(LUAL_BUFFERSIZE)
#define LUARCU_MAXWALK		(16)
```
The bounds of a table. `LUARCU_DEFAULT_SIZE` is the buckets `rcu.table()` takes when the script
names none, and `LUARCU_MAXSIZE` the most a table takes, past which its size in bytes wraps. A key
stays under `LUARCU_MAXKEY` bytes, `LUAL_BUFFERSIZE`, 256 in the kernel, so it takes up to 255. A
store of a table walks the tables it holds for a cycle, and fails with `ELOOP` past
`LUARCU_MAXWALK` tables holding tables.

### luarcu\_newtable
```C
lunatik_object_t *luarcu_newtable(size_t size, lunatik_opt_t opt);
```
Creates an `rcu.table` of `size` buckets, clamped from `1` to `LUARCU_MAXSIZE` and rounded up to a
power of two, with `opt` added to its class's `LUNATIK_OPT_SOFTIRQ`, apart from any state, as
[`lunatik_createobject`](#lunatik_createobject) does: it allocates with `GFP_ATOMIC` and never
sleeps. The caller holds the one reference and hands the table to a runtime with
[`lunatik_pushobject`](#lunatik_pushobject). Returns `NULL` when the allocation fails.
`lunatik_run.ko` creates `lunatik_env` with it.

### luarcu\_getvalue
```C
void luarcu_getvalue(lunatik_object_t *table, const char *key, size_t keylen, lunatik_value_t *value);
lunatik_object_t *luarcu_getobject(lunatik_object_t *table, const char *key, size_t keylen);
```
`luarcu_getvalue` reads into `value` the entry of `table` at the `keylen` bytes of `key`, under
`rcu_read_lock()`: it takes no lock and never sleeps, so any context reads. A key with no entry, and
one whose object a writer is releasing, read as nil, `LUA_TNIL`. An object comes with a reference
the caller owns, which it drops with [`lunatik_putobject`](#lunatik_putobject) or hands to a state
with [`lunatik_pushvalue`](#lunatik_value_t). `luarcu_getobject` returns the object alone, with that
reference, and `NULL` for an entry that holds no object. Neither checks that `table` is an
`rcu.table`.

### luarcu\_setvalue
```C
int luarcu_setvalue(lunatik_object_t *table, const char *key, size_t keylen, lunatik_value_t *value);
int luarcu_setobject(lunatik_object_t *table, const char *key, size_t keylen, lunatik_object_t *obj);
```
`luarcu_setvalue` stores `value` at `key`, replacing the entry there, and a nil value removes it; it
takes a reference of its own on an object, so the caller keeps its own. It returns `0`; `-ENOMEM`
for a value other than nil when its entry cannot be allocated or the key takes `LUARCU_MAXKEY` bytes
or more; and `-ELOOP` for an `rcu.table` that is `table` or reaches it, or that reaches more than
`LUARCU_MAXWALK` tables holding tables. It checks nothing else of `value`: the caller passes what
[`lunatik_checkvalue`](#lunatik_value_t) reads, never a `LUNATIK_OPT_SINGLE` object. It allocates
with `GFP_ATOMIC`, through [`lunatik_maskgfp`](#lunatik_maskgfp), and takes the table's lock, a
spinlock taken with interrupts off only where they already are, so any context writes; but a table
a probe handler writes is not written from another runtime with interrupts on, as the `rcu` module
says. The value a store replaces or removes is dropped with [`lunatik_putobject`](#lunatik_putobject)
once the lock is let go. `luarcu_setobject` stores `obj`, which is not `NULL`.

---

## luaskb

`lib/luaskb.h` is the C side of the `skb` module, `luaskb.ko`: a binding that hands a callback the
packet it runs for attaches one skb object as the callback registers and points it at each packet
while the callback runs, as `netfilter` and `tc` do. The class is `LUNATIK_OPT_SOFTIRQ` and
`LUNATIK_OPT_SINGLE`, and an skb's views are [data](#luadata) objects.

### luaskb\_t
```C
enum {
	LUASKB_NET,
	LUASKB_MAC,
	LUASKB_DATA,
	LUASKB_VIEWS
};

typedef struct {
	struct sk_buff *skb;
	lunatik_object_t *view[LUASKB_VIEWS];
	lunatik_object_t *hook;
	u64 gen;
	bool kfunc;
	bool copied;
	unsigned char *bytes;
	size_t size;
} luaskb_t;
```
The private of an skb object: the packet, `NULL` outside a callback; the data object `skb:data()`
returns for each start, at the network header, at the MAC header and at `skb->data`; for a copy,
the hook's skb object it was copied from, which it holds and reads its device from, `NULL` for that
object; the callbacks the object was cleared after, which a copy takes from the skb it is copied
from, so it reads its hook's device only while that callback runs; whether the packet comes
through a kfunc, where `resize`, `checksum` and `copy` refuse a non-linear skb rather than linearize it
and `skb:data()` views a copy of one, and a head a clone shares is not unshared: `skb:data()` returns a
read only view of it, and `resize` and `checksum` refuse it; whether `bytes` holds the callback's
packet; and the buffer `skb:data()` copies a kfunc's non-linear packet into, from its head, and its
size, the largest such packet the object has seen with its headroom. Its release frees `skb` and
`bytes` and drops `hook`, so a binding clears the packet it does not
own before the last reference goes, with [`luaskb_clear`](#luaskb_reset) or `luaskb_close`.

### luaskb\_foreachlayer
```C
#define luaskb_foreachlayer(layer)
#define luaskb_foreachview(lskb, layer, object)
```
`luaskb_foreachlayer` declares `int layer` and walks it over the indices of the views;
`luaskb_foreachview` walks the views `lskb` holds, with `object` set to each.

### luaskb\_attach
```C
lunatik_object_t *luaskb_attach(lua_State *L, bool kfunc);
```
Creates an skb object holding no packet, pushes its userdata and returns it; `kfunc` is the field of
[`luaskb_t`](#luaskb_t), `true` for `tc`. It calls [`lunatik_require`](#lunatik_require) first, and
creates the three views, `LUNATIK_OPT_SINGLE` as the skb is, each anchored in the registry under its
own address and held by a reference the skb's release drops; the skb's `__gc` clears them and drops
their anchors. Raises `not enough memory`. A binding attaches it once, with
[`lunatik_attach`](#lunatik_attach) or [`luakfunc_attach`](#luakfunc_attach).

### luaskb\_reset
```C
void luaskb_reset(lunatik_object_t *object, struct sk_buff *skb);
void luaskb_clear(lunatik_object_t *object);
void luaskb_close(lunatik_object_t *object);
```
`luaskb_reset` points the skb object at `skb` for the callback about to run, taking no reference and
no lock, and is a macro; a view reads the packet once `skb:data()` points it there. `luaskb_clear`
clears each view, so one kept past the callback reads nothing, the packet, so every method
raises `skb is not set`, and `copied`, so the next callback's `skb:data()` copies its own packet, and
counts the callback in `gen`, so a copy made while it ran reads no
device past it: a binding calls it once the callback returns, before it releases the runtime's lock.
`luaskb_close` clears the
object and drops a reference the caller holds, as a binding's `release` does. None sleeps, so a
handler calls them in any context.

---

## luatask

`lib/luatask.h` is the C side of the `task` module, `luatask.ko`: a task object holds a reference on
a `struct task_struct`, its private, and `task.current()`, `thread:task()` and `scx_ctx:task()` hand
one to a script. The class is `LUNATIK_OPT_SOFTIRQ` and `LUNATIK_OPT_EXTERNAL`.

### luatask\_attach
```C
lunatik_object_t *luatask_attach(lua_State *L, struct task_struct *task);
```
Creates a task object for `task`, taking a reference on it that the object's release drops, pushes
its userdata and returns it. `task` may be `NULL`, for an object a binding points at each task with
`luatask_reset`, as `scx` does; until then, its methods raise `closed object`. It calls
[`lunatik_require`](#lunatik_require) first. Raises `not enough memory`.

### luatask\_reset
```C
void luatask_reset(lunatik_object_t *object, struct task_struct *task);
void luatask_clear(lunatik_object_t *object);
void luatask_close(lunatik_object_t *object);
```
`luatask_reset` points the object at `task`, which may be `NULL`, taking a reference on it, and
drops the one it held on the task before. `luatask_clear` points it at none, after which its
methods raise `closed object`, and `luatask_close` clears it and drops a reference the caller holds
on the object, as a binding's `release` does. They take no lock and never sleep, since
`put_task_struct` may be called in atomic context, so `scx` points its object at the task it
schedules from inside the scheduler.

