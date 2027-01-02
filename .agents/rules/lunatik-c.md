---
paths:
  - "**/*.c"
  - "**/*.h"
---

# Object model

`lunatik_newobject(L, class, size, opt)` allocates and pushes a userdata;
`lunatik_createobject(class, size, ...)` allocates without a Lua state.

* `LUNATIK_OPT_EXTERNAL` in the class's `opt` means `object->private` is a pointer Lunatik does not
  own and will not free. The `release` callback still runs.
* A Lunatik class's cleanup belongs in an explicit `detach`/`stop`, not hidden in `release`.
  `release` should be a noop unless there is no alternative.
* Do not name a C internal allocator of a Lunatik binding `luaXXX_new`. That name implies the object
  is constructible from Lua. Use `luaXXX_attach` when it is not.
* Objects a C module pre allocates but exposes to Lua use `lunatik_createobject` plus
  `lunatik_pushobject`, which clones under a reference of its own and refuses a
  `LUNATIK_OPT_SINGLE` object.

A registration a percpu script makes once for all its runtimes, a hook or a kernel thread, lives
in the private of an object from `lunatik_percpudata`, of a class the binding declares for it, whose
`release` the percpu object runs before closing the runtimes. A binding that keeps a global list
or a use count of its own to find what the other runtimes registered is doing the object's job.

That registration arms before the set exists. `lunatik_percpu` creates the runtimes one at a time and
writes each per-CPU slot last, after that runtime's script body has run, so a hook or a kprobe armed
from the first body fires while the other slots are still NULL — and the body is where it must be armed,
since `lunatik_percpudata` refuses to create shared data once the runtime is ready. Whatever dispatches
through a percpu object therefore has to survive a runtime that is not published yet: `lunatik_run`
answers `-ENXIO`, as it already does for a runtime whose script is still loading.

A reusable per hook object, reset, passed to Lua and cleared afterwards, lives in the table the binding
registers for the callback, beside the function, as `lib/luanetfilter.c` keeps its `skb`: what removes the
callback removes the object, which has no registry entry of its own to undo. Follow it rather than inventing
a variant.

A fact about a runtime has two homes, and which one is decided by who sets it. The core's live in
`lunatik_runtime_t` (`lunatik.h`), which embeds the runtime's object as its first member, so the
object's free frees it, and which every task that holds a reference reaches through
`lunatik_runtimeof`: the CPU, the percpu set and `ready` are there, and what only a runtime holds
costs no other object anything. One only a binding sets and reads lives in the registry under the
binding's own static key, as `luakfunc_env_key` and `fsnotify`'s callback flag do; the registry is
one per state and every coroutine shares it. Lua's extra space holds the runtime's pointer alone,
which `lunatik_toruntime` reads: `lua_newthread` copies it into every coroutine when it is made and
`lua_close` frees it with the state, so a fact kept there is right only while fixed and only while
the state lives. A core field the core neither sets nor reads is a contract the core cannot keep: a flag kept in the
extra space reads clear in a coroutine made before it was set and stays set in one made inside, and
`tools/checks/extraspace.sh` names a change that sizes the extra space again. The home of a field is
part of the design that was agreed, not a detail below it. A registry slot a callback writes is seeded where a protected call runs, the constructor: the
dispatch path runs outside one, and a first insertion that rehashes and fails to allocate aborts
the state, where a boolean stored on an existing node cannot.

# C of Lunatik

What Lunatik's C adds beside `harness/.agents/rules/c.md` and `harness/.agents/rules/kernel.md`:

* The `l` prefix on a Lua binding (`lunatik_lruntime`) exists to disambiguate from a C function of
  the same name. Without that collision, the plain name is the right one.
* Kernel headers first, then a blank line, then `#include <lunatik.h>`. Do not remove that blank line.
* `<lua.h>` and `<lauxlib.h>` are already pulled in by `lunatik.h`.
* Lunatik has no floats. Do not check `lua_isinteger`.
* A sequence two bindings spell is one helper, in `include/lunatik.h` when its calls are the core's, and
  `harness/tools/checks/core-helper.sh` names the sequence a change adds that another file already spells.
* A secondary check that must always follow a `LUNATIK_PRIVATECHECKER` (a field that must be set,
  the class identity of the object) goes in the macro's vararg body, in the mold of `luaskb_check`;
  `L` and `ix` are in scope there. A hand written checker only when the macro's shape does not fit.
* A method that reads `private` as its own type checks the class first. `lunatik_checkobject`
  accepts any Lunatik object, so a foreign object's private read through this class's pointer is a
  kernel crash reachable from Lua: `getmetatable(a).method(b)` is one line of script. The check is
  `lunatik_argcheckclass` in the checker's body, or in a hand written checker when the cast needs
  `__force`.
* A check on the runtime or the execution context is named for what it examines, as
  `lunatik_checkruntime` and `lunatik_checkclass` are. Its message is a `LUNATIK_ERR_*` constant, and
  a condition the family has no check for gets its `lunatik_check*` helper beside the others in
  `lunatik.h` and its name in the `guards` key of `.agents/harness.conf`, which the mount's
  `guards.sh` reads, so a change that drops it is named; `tools/checks/idioms.sh` names a refusal
  spelled as a literal.
* An integer that names a kernel identity, a pid, is bounded with `lunatik_checkinteger` before the
  cast the kernel's type takes, as `socket.new` bounds the pid it resolves a namespace by:
  `(pid_t)luaL_optinteger` read `2^32 + 1` as pid 1 in `linux.netns`, and `tools/checks/idioms.sh`
  names the cast.
* A method Lunatik's monitor leaves unwrapped, a `close` or a `stop`, reads the object's private under the
  object lock, and what it decides on that read it does under the same hold: a read outside it can find what a
  sharer's close freed, and a read and a close under two holds let a sharer's join slip between them.
* State one method sets and another reads, a key `setkey` stores for the `digest` after it, is two holds
  of the Lunatik object's lock, and a sharer's call lands between them: a class whose object more than one runtime
  reaches, by a clone or an `rcu.table`, says in its doc that the object is one runtime's at a time, or
  takes that state in the call that reads it.
* A size, length or count that arrives from Lua is bounded with `lunatik_checkbounds`. What the bound
  does not buy is silence from the kernel: a script reaches the Lua state's allocator with a size no
  binding named, `("x"):rep(1 << 40)` among them, so it is that allocator that asks for
  `__GFP_NOWARN`, since Lua turns the NULL into an error the script sees.
* Work moved off a path that runs on a failure onto one every Lunatik runtime runs is weighed in what each
  runtime then keeps, a percpu script's CPUs multiplying it, against what it saves where the failure
  happens: #1867 kept its raise building the method's quoted name, which costs nothing until a method
  fails, over a string built for every wrapped method of every runtime at class creation.
* A wrapper written to fit a macro whose varargs already take the call is a copy too, as
  `lunatik_attach(L, obj, field, lunatik_newobject, &class, 0, opt)` shows.
* An errno crosses Lunatik's C negative: `lunatik_throw(L, -EINVAL)`, or the raw return of the call
  that failed, and `lunatik_pusherrname` takes the absolute value at the Lua boundary.

