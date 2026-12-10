---
paths:
  - "**/lib/**"
  - "**/lunatik*.c"
  - "**/lunatik*.h"
  - "**/include/**"
  - "**/common/**"
  - "**/examples/**"
  - "**/tests/**"
  - "**/autogen/**"
  - "**/driver.lua"
  - "**/lua/**"
  - "**/klibc/**"
---

# The kernel side of Lunatik

What AGENTS.md, rule 2, and "Deciding what to change" hold the kernel side of the tree to, where these paths name it.

## Execution contexts

A runtime is created in one of three contexts, and this decides what its code may do:

| Context | How | Allocation | Lock | May sleep |
|---------|-----|-----------|------|-----------|
| process | default, and always for `spawn` | `GFP_KERNEL` | mutex | yes |
| softirq | `lunatik run --context=softirq <script>` | `GFP_ATOMIC` | `spin_lock_bh`; `spin_lock_irqsave` with IRQs already off | no |
| hardirq | `lunatik run --context=hardirq <script>` | `GFP_ATOMIC` | `spin_lock_irqsave`, always | no |

Netfilter and XDP hooks need a softirq runtime, kprobes a hardirq one: a kprobe fires wherever the
probed code runs, an interrupt handler included, and there it would spin forever on a runtime lock
its own CPU holds unless that lock turns interrupts off.
A softirq object reached with IRQs already off, as an `rcu.table` written from a kprobe handler is,
locks with `spin_lock_irqsave`: a bottom-half unlock there runs the pending softirqs inline, inside
the probe.

The script body itself runs once at runtime creation, in process context, before the runtime is armed.
So registering hooks at the top level of a `softirq` script is legal and may sleep. Everything that
runs later, from a hook, may not.

Use `lunatik_cannotsleep(L, ...)` to reject a sleeping entry point called from an IRQ context runtime
rather than letting it deadlock the machine.

Which runtime of a percpu script a callback reaches is the CPU it fires on, and nothing else ties a
flow to one of them: the packets of one connection reach several. State that must see a whole flow
belongs in what the runtimes share, the runtime holds what is per-CPU. Which CPU each path lands on
is traced in `doc/guide/03-percpu.md`.

### Kernel threads

A script for `lunatik spawn` must return the thread body, poll for a stop request, and yield.
Violating any of these hangs the machine:

    local thread = require("thread")
    local linux  = require("linux")

    return function()
        while not thread.shouldstop() do
            -- non blocking work only
            linux.schedule(100)
        end
    end

The thread body runs holding the runtime lock, and `stop()` waits for it to return. A stop ends a wait
that reads signals: `kthread_stop()` sets `TIF_NOTIFY_SIGNAL` on the task before it wakes it, so a
`sock:receive()` with no timeout returns `ERESTARTSYS`, a `linux.schedule()` returns early, and a wait
for another runtime's lock, in `resume`, `stop`, `thread.run` and every monitored method, raises
`EINTR`. One thing it does not end, and it makes the thread unstoppable: a wait that goes back to
sleep without reading a signal, the lock a `device` file operation or a kernel call takes among them.
The runtime that calls `thread.run()` keeps the thread and stops it as it ends, so a worker another
body starts and drops ends with that body's runtime, as `examples/echod`'s workers do; an end made
on the thread's own body leaves the thread to run until that body returns.

A body that races another thread, a stress, pauses once per slice of its running rather than once
per turn: `linux.schedule()` sleeps until a timer fires whatever the timeout, 0 included, so a pause
per turn starves the race the stress is for.

## Deciding what to change

The comparison starts in the kernel. Before a mechanism is written over a kernel primitive, the
kernel's own answer to the same problem is read, `Documentation/` for the family and the primitive's
users under `lib/` and `kernel/`, and the commit body names the facility the shape was compared with,
or the page that offers none: a reader that must block has SRCU, a walk that drops the lock has the
contract the comment on `rhashtable_walk_enter` states, and a deferral of frees while readers sleep,
written by hand, is SRCU again. `tools/checks/kernel-answer.sh` names a commit whose body carries no
such comparison. An object the binding keeps past the code that lent it is compared resource by
resource: each keeper the comparison reads, the kernel's own code that keeps such an object, is read
for every resource the object carries, a device, a route, a conntrack entry, and the body names the
line each keeper has for each. An earlier push of #2099 read `nf_queue` and the socket receive queue
for the device alone and dropped the copy's route, as `ip_frag_queue` does, where those two force it
with `skb_dst_force`, as the merged one does.

Of code another project wrote, what the Lua of `lua/` compiles
is exported from the Lunatik side, as `lunatik_core.c` exports `luaS_hash` for `luarcu`, what klibc
offers is linked, as `Kbuild` links its division helpers into `lunatik.ko`, and what neither offers is
written over the kernel's primitives. `tools/checks/copied.sh` names a function a change adds that
spells a run of another project's tokens under no note.

Every example `tools/checks/examples-touched.sh` lists for the changed files is named in the pull
request body with what it did, ran, only loaded or not run and why; `tools/checks/examples-named.sh`
fails a body that leaves one unnamed, and `pr-body-guard.sh` runs it when a pull request opens.

`tools/checks/shadowed-readers.sh` lists the readers of a field a change keeps its own copy of, each
one a decision (`harness/.agents/rules/code.md`).

A primitive every class inherits, the lock, the allocator, the context check, is changed for the
caller that needs it, in the arm that caller takes. Widening it to every arm because that is simpler
is a contract change for the callers that were already correct, and it belongs in the first line of
the commit body, naming what moves, never in a footnote of the pull request. A kprobe handler writing an
`rcu.table` needs interrupts off, and #891 keyed that on `irqs_disabled()`, the kernel's own rule,
leaving netfilter and XDP under bottom halves. `tools/checks/blast-radius.sh` lists what a changed
primitive reaches, on the file it left as well as the file it arrived in. A bound on what every
script shares, the kernel stack the C budget prices among them, is measured over the forms the tree's
own tools ship a script in as well as over the suite as installed: chunks `lunatic` compiles, which
`BYTECODE=1` installs, and modules `tools/shade.sh` encrypted, required in chains. It holds where the
resource is spent, not where the bound is read: a recursion that consults nothing is outside it
whatever the measurement showed, and `tools/checks/recursion.sh` lists the ones in the Lua the kernel
links.

* A check removed as redundant is traced to whoever establishes its invariant (`harness/.agents/rules/code.md`):
  `invoke`'s type check is redundant because `attach` validates the callback first, so it is always a
  function there; a `pcall` that would catch a bad value anyway is a second reason, not the trace.
  A binding's Lua half establishes invariants
  the same way: where it guarantees a precondition, the C takes it, and what stays in C is the check
  whose absence crashes the kernel. That is what the split is for, and re-validating in C undoes it.
  A context that makes a family of refusals unreachable removes those it covers, route by route, and
  keeps the ones its rule leaves open; a mechanism a removal makes necessary is the removal going past
  what the trace showed. `guards.sh` counts the context checks, `lunatik_checkarmed`,
  `lunatik_checkrtnl`, `lunatik_checkowner` and `lunatik_checkirqs`, so `guard-removed.sh` names one
  a change drops.
* Of the refusals `harness/.agents/rules/code.md` calls a legitimate outcome, `tools/checks/idioms.sh` names a load
  of one mode.
* A hazard is refused before it is engineered around. Where a context makes an operation unsafe, the
  operation is refused in that context, and a context is made where none names it yet; a deferral, a
  queue or a worker that keeps the unsafe call working buys a capability, and is weighed as one against
  the refusal that makes the hazard unreachable. A netdevice callback runs under RTNL, and a softirq
  runtime closes that family: nothing in it sleeps, so nothing waits on RTNL, and `lunatik_checkarmed`
  refuses under RTNL the replay the registration delivers before the runtime is armed.
* A prohibition and a capability are two things. Where the safe form of an operation needs a facility
  a later kernel adds, the binding refuses the operation where the facility is missing and uses it
  where it exists, behind a version guard, and does not reimplement it: a copy of the kernel's answer
  written here is a mechanism every later change serves, and it outlives the releases it was written
  for. A facility is looked up by what it calls as well as by its name: #1718 first refused `print`
  under the runqueue lock, reading that no release exports `printk_deferred`, where its callee,
  `vprintk_emit` at `LOGLEVEL_SCHED`, is exported in every release of the range, and the maintainer
  then took that call in place of the refusal and of a buffer flushed from a worker.
* A guard keys on a property that is true by construction where it is enforced, never on a proxy that
  merely correlates. That a registration is global is such a property. A netfilter hook number is not:
  the same hook runs in softirq or in process context depending on the path the packet took.
* A refusal is written for the resource, not for the entry point that showed the hang: the matrix it
  is held to lists every route from Lua to the lock or the call it protects, found by grepping what
  acquires it, `lunatik_lock`, `lunatik_closeprivate`, `lunatik_run` or the kernel call, and each
  route names its refusal or why it needs none. A refusal of `runtime:stop()` for the
  runtime's own lock covers `runtime:resume()`, `percpu:resume()` and `thread.run` too, which take
  it. The routes are everything the path runs while it holds the lock, the binding's own calls among
  them, not only what a script calls: a raise the dispatch logs is a printk under that lock.
* A guard in the core is for the honest mistake: the wrong object at an index, a size no binding can
  serve, a call that sleeps from a hook. The registry, a class metatable and an object's `__gc` are
  the runtime's own bookkeeping, and a script that reaches into them, `obj:__gc()`,
  `debug.getregistry()`, `getmetatable(obj).__gc = nil`, is out of contract, as one that spins in a
  hook is: root loaded it on the machine it breaks, and no guard closes that. A finding whose stimulus
  is such a script closes as not a defect, whatever it traces from there.
* A change that puts a route out of contract, a prohibition the binding's documentation now states,
  reads the open issues filed on that route in the same breath: one whose stimulus the prohibition
  covers is a capability and not a defect, relabelled or closed with the reason.
* The core and its bindings are not shaped by a consumer or by an example. An example that cannot
  be written, or that reaches what it needs through a channel no contract states, is evidence of a
  gap in the API; what fills that gap is decided from what the binding is for, and the commit and
  the pull request argue it that way.

