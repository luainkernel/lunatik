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

What Lunatik's AGENTS.md, rule 2, and "Deciding what to change" hold the kernel side of the tree to, where these
paths name it, beside `harness/.agents/rules/kernel.md`.

## Execution contexts

A Lunatik runtime is created in one of the three contexts the harness's table lists, and this decides
what its code may do: process, the default and always for `lunatik spawn`; softirq, `lunatik run
--context=softirq <script>`; and hardirq, `lunatik run --context=hardirq <script>`. Netfilter and XDP
hooks need a softirq runtime, kprobes a hardirq one, since a runtime lock that does not turn interrupts
off spins forever under a kprobe that fires on the CPU that holds it.

The script body of a Lunatik runtime runs once at its creation, in process context, before the runtime
is armed. So registering hooks at the top level of a `softirq` script is legal and may sleep.
Everything that runs later, from a hook, may not.

Use `lunatik_cannotsleep(L, ...)` to reject a sleeping entry point called from an IRQ context runtime
rather than letting it deadlock the machine.

Which runtime of a Lunatik percpu script a callback reaches is the CPU it fires on, and the packets of
one connection reach several: state that must see a whole flow belongs in what the runtimes share, the
runtime holds what is per-CPU. Which CPU each path lands on is traced in `doc/guide/03-percpu.md`.

### Kernel threads

A script for `lunatik spawn` must return the thread body, poll for a stop request, and yield.
Violating any of these hangs the machine:

    local thread = require("thread")
    local linux  = require("linux")
    -- the body lunatik spawn runs
    return function()
        while not thread.shouldstop() do
            -- non blocking work only
            linux.schedule(100)
        end
    end

The thread body runs holding the Lunatik runtime's lock, and `stop()` waits for it to return. Of the
waits a stop ends (`harness/.agents/rules/kernel.md`), a `sock:receive()` with no timeout returns
`ERESTARTSYS`, a `linux.schedule()` returns early, and a wait for another runtime's lock, in `resume`,
`stop`, `thread.run` and every monitored method, raises `EINTR`; the lock a `device` file operation
takes is one it does not end. The runtime that calls
`thread.run()` keeps the thread and stops it as it ends, so a worker another body starts and drops ends
with that body's runtime, as `examples/echod`'s workers do; an end made on the thread's own body leaves
the thread to run until that body returns.

`linux.schedule()` sleeps until a timer fires whatever the timeout, 0 included, so a Lunatik thread that
races another calls it once per slice of its running and not once per turn.

## Deciding what to change

Of code another project wrote, what the Lua of `lua/` compiles is exported from the Lunatik side, as
`lunatik_core.c` exports `luaS_hash` for `luarcu`, what klibc offers is linked, as `Kbuild` links its
division helpers into `lunatik.ko`, and what neither offers is written over the kernel's primitives.
The mount's `copied.sh` names a function a change adds that spells a run of `lua/`, `luac/` or klibc
under no note.

Every example `tools/checks/examples-touched.sh` lists for the changed files is named in the pull
request body with what it did, ran, only loaded or not run and why; `tools/checks/examples-named.sh`
fails a body that leaves one unnamed, and `pr-body-guard.sh` runs it when a pull request opens.

A kprobe handler writing an `rcu.table` needs interrupts off, and #891 keyed that on `irqs_disabled()`,
the kernel's own rule, leaving netfilter and XDP under bottom halves: the primitive every Lunatik class
inherits changed in the arm that caller takes. `tools/checks/blast-radius.sh` lists what a changed
primitive reaches, on the file it left as well as the file it arrived in. A bound on what every script
shares, the kernel stack the C budget prices among them, is measured over the forms Lunatik's own tools
ship a script in as well as over the suite as installed: chunks `lunatic` compiles, which `BYTECODE=1`
installs, and modules `tools/shade.sh` encrypted, required in chains. `tools/checks/recursion.sh` lists
the recursions in the Lua the kernel links that consult nothing.

* A check removed as redundant is traced to whoever establishes its invariant
  (`harness/.agents/rules/code.md`): in Lunatik, `invoke`'s type check is redundant because `attach`
  validates the callback first, so it is always a function there; a `pcall` that would catch a bad value
  anyway is a second reason, not the trace. A context that makes a family of refusals unreachable
  removes those it covers, route by route, and keeps the ones its rule leaves open; a mechanism a
  removal makes necessary is the removal going past what the trace showed. The context checks,
  `lunatik_checkarmed`, `lunatik_checkrtnl`, `lunatik_checkowner` and `lunatik_checkirqs`, are in the
  `guards` key of `.agents/harness.conf`, so the mount's `guard-removed.sh` names one a change drops.
* Of the refusals `harness/.agents/rules/code.md` calls a legitimate outcome, `tools/checks/idioms.sh`
  names a load of one mode.
* A netdevice callback runs under RTNL, and a softirq runtime of Lunatik closes that family: nothing in
  it sleeps, so nothing waits on RTNL, and `lunatik_checkarmed` refuses under RTNL the replay the
  registration delivers before the runtime is armed.
* A refusal of Lunatik is written for the resource, found by grepping what acquires it, `lunatik_lock`,
  `lunatik_closeprivate`, `lunatik_run` or the kernel call: a refusal of `runtime:stop()` for the
  runtime's own lock covers `runtime:resume()`, `percpu:resume()` and `thread.run` too, which take it.
* The scripts that reach into Lunatik's own bookkeeping, `obj:__gc()`, `debug.getregistry()`,
  `getmetatable(obj).__gc = nil`, are out of contract, and the `stimulus` key of `.agents/harness.conf`
  spells them for the mount's `contract.sh`.

