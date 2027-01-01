# Running scripts

## The lunatik command

```Shell
usage: lunatik [-h | -V]
       lunatik [-i] [-e <chunk>]
       lunatik load | unload | reload | status
       lunatik run [-c process | softirq | hardirq] [-p] [--dev=<ifname>]...
                   [--first | --before=<script> | --after=<script>] <script>
       lunatik attach --dev=<ifname> [--dev=<ifname>]...
                      [--first | --before=<script> | --after=<script>] <script>
       lunatik detach --dev=<ifname> [--dev=<ifname>]... <script>
       lunatik spawn <script>
       lunatik stop <script>...
       lunatik list
       lunatik test [<suite>]
       lunatik compile [<lunatic argument>...]
       lunatik bpf [--btf=<file>] [--scripts=<dir>] [-o <object>] <program>
       lunatik bpf --errors <script>
```

* `-h`, `--help`: print the usage
* `-V`, `--version`: print the version of the loaded Lunatik, or fail when it is not loaded
* `-e <chunk>`, `--eval=<chunk>`: run the chunk in the kernel and print what it returns, as
  `sudo lunatik -e 'return _VERSION'` does; unlike a REPL line, an expression needs its `return`
* `-i`, `--interactive`: enter the REPL after `-e`
* `-c <context>`, `--context=<context>`: the context `run` creates the runtime in
* `-p`, `--percpu`: `run` creates one runtime per CPU id
* `--dev=<ifname>`: a device `run` or `attach` attaches the script's compiled program to, or `detach`
  takes it off, given once for each device (see [Compiled programs](#compiled-programs))
* `--first`, `--before=<script>`, `--after=<script>`: the place `run` or `attach` gives the script's TC
  programs on each device, one of the three at most, last without one (see
  [The place of a program](#the-place-of-a-program))
* `-o <object>`, `--output=<object>`: the object `bpf` writes
* `--btf=<file>`: the kernel BTF `bpf` reads the types of, `/sys/kernel/btf/vmlinux` by default
  (see [Program files](#program-files))
* `--scripts=<dir>`: the directory `bpf` reads the kernel scripts a program file requires from,
  `/lib/modules/lua` by default (see [Program files](#program-files))
* `--errors`: `bpf` reports the errors of the script's compiled program, and takes no other option

* <code>load</code>: load Lunatik kernel modules; one that fails to load does not fail the command:
  `modprobe` prints its error on stderr and the load goes on, so read `lunatik status` and the kernel log
* `unload`: take down every compiled program a `run` attached, stop every running script, then
  unload Lunatik kernel modules, failing with `couldn't unload <modules>: in use` when something still
  holds one, as another process holds `luadevice` in a REPL, or a program loaded outside `run` the
  module whose function it calls. A program holds that module until the kernel frees it, shortly after
  its takedown, and the unload gives it up to a second for that before it fails
* `reload`: take down every compiled program, stop every running script and reload Lunatik kernel
  modules, failing with
  `couldn't replace <modules>: loaded from another build` when a module that could not be unloaded
  is not the installed file
* `status`: show which Lunatik kernel modules are currently loaded, and name a loaded module that
  is not the installed build
* `test [suite]`: run installed test suites (see [Development](06-development.md))
* `compile <arguments>`: run `lunatic` with the given arguments (see [lunatic](#lunatic))
* `bpf [--btf=<file>] [--scripts=<dir>] [-o <object>] <program>`: compile a program file into a
  BPF object (see [Program files](#program-files))
* `bpf --errors <script>`: print the errors of the compiled program a `run` of the script attached,
  a line for each place it stopped at, `<n> <file>:<line>: <reason>`, failing on a script with
  nothing pinned under its root (see
  [When a program cannot be compiled or computed](https://luainkernel.github.io/luaebpf/topics/08-luaebpf.md.html#when-a-program-cannot-be-compiled-or-computed))
* `list`: show which runtime environments are currently running, one script a line, in order of name;
  it loads no module, and prints nothing where none is loaded
* `run [-c softirq | hardirq] [-p] [--dev=<ifname>]... [--first | --before=<script> | --after=<script>] <script>`: create a new runtime environment to run the script `/lib/modules/lua/<script>.lua`; pass `--context=softirq` for hooks that fire in softirq context (netfilter, XDP), or `--context=hardirq` for hooks that can fire inside an interrupt handler or with interrupts off (kprobes); optionally pass `--percpu` to create one runtime per CPU id, dispatched to the runtime of the CPU the callback runs on. The script runs once per runtime and can read its id with `lunatik.cpu()`; the runtimes share a netfilter hook and a kprobe, and constructors whose registration is global fail at load in a percpu runtime. A runtime is a CPU, not a connection: see [Per-CPU scripts](03-percpu.md). Where `/usr/local/lib/bpf/luaebpf/<script>.bpf.o` exists, `run` also loads and attaches that program: see [Compiled programs](#compiled-programs)
* `attach --dev=<ifname> [--dev=<ifname>]... [--first | --before=<script> | --after=<script>] <script>`:
  attach the compiled program of a running script to more devices (see
  [The devices of a run](#the-devices-of-a-run))
* `detach --dev=<ifname> [--dev=<ifname>]... <script>`: take the compiled program of a running script off
  the devices named, leaving the others (see [The devices of a run](#the-devices-of-a-run))
* `spawn <script>`: create a new runtime environment for the script `/lib/modules/lua/<script>.lua`,
  always in process context, and run the function it returns in a kernel thread; it takes no
  context and no percpu, and the function follows the rules of *Kernel threads* below
* `stop <script>...`: stop the runtime environment created to run each script and take down the
  compiled program its run attached, failing on a script nothing runs
* no command, `sudo lunatik`: start a _REPL (Read–Eval–Print Loop)_, with its banner and prompts on
  a terminal; on a pipe it runs each line it reads and prints only what the lines return. Each
  entry is a chunk of its own, so a `local` is gone on the next line while a global stays; an entry
  that is not complete yet continues on the next line. Every invocation of the CLI, `-e` included,
  runs its chunks in one process-context runtime, so a hook that needs softirq or hardirq is
  registered from a script started with `lunatik run --context=<context>`

An operation the kernel refuses exits 1 with `lunatik: <message>` on stderr and nothing on stdout,
and a wrong invocation exits 2 with the usage on stderr.

The CLI reaches the kernel through `/dev/lunatik`, whose protocol is internal to it: a tool drives
Lunatik through the `lunatik` command, not through the device. A driver whose reply carries no
status, as the one a release before 5.0 loads, fails every command that reaches it with
`lunatik: couldn't read /dev/lunatik: loaded from another build`; unload that release with its own
CLI before installing another over it, or reboot. A driver of a later release that is older than the
CLI, as those from 5.0 to 5.2 are, can fail them with the same message, all but `unload` and
`reload`: `sudo lunatik reload` puts the installed build in its place.

## Execution contexts

A runtime is created in one of three contexts, and this decides what its code may do:

| Context | How | Allocation | Lock | May sleep |
|---------|-----|-----------|------|-----------|
| process | default, and always for `spawn` | `GFP_KERNEL` | mutex | yes |
| softirq | `lunatik run --context=softirq <script>` | `GFP_ATOMIC` | `spin_lock_bh`; `spin_lock_irqsave` with IRQs already off | no |
| hardirq | `lunatik run --context=hardirq <script>` | `GFP_ATOMIC` | `spin_lock_irqsave`, always | no |

A kernel built with `CONFIG_PREEMPT_RT` creates no hardirq runtime, and refuses one with `hardirq
runtime not allowed on PREEMPT_RT, where a spinlock sleeps` before its script runs: there
`spin_lock_irqsave` neither turns interrupts off nor spins, and may sleep where a kprobe handler
or the scheduler cannot. A hook that needs a hardirq runtime, a kprobe among them, is not available
on such a kernel.

A binding that registers a hook checks that the runtime registering it has the context the hook
fires in, and raises `runtime context mismatch: <class> needs <context>` from a runtime of another
context. A class whose objects may sleep is a process-context class, and creating one of its
objects from a softirq or hardirq runtime raises `'<class>': process-context class in
interrupt-context runtime`. A method of a shared object whose lock is a spinlock, a softirq or
hardirq one, runs under that lock, and the runtime that calls it allocates with `GFP_ATOMIC` until
it returns, a process runtime included.

The script body itself runs once, in process context, before the runtime is armed, so registering
hooks at its top level may sleep. Everything that runs later, from a hook, may not. A runtime is
armed once its script body returns; from then on, in a softirq or hardirq runtime, a call that
sleeps, such as creating or stopping a kprobe, raises `not allowed once the runtime is armed`.

## Kernel threads

A script for `spawn` returns the thread body. The body polls `thread.shouldstop()` and yields, and
bounds every call that blocks with a timeout: `lunatik stop` waits for the body to return, and a body
that never returns keeps it waiting. An error the body raises goes to the kernel log.

```Lua
local thread = require("thread")
local linux  = require("linux")

return function()
	while not thread.shouldstop() do
		-- non blocking work only
		linux.schedule(100)
	end
end
```

A path a script looks up on a kernel thread, a thread body or a callback a kernel thread runs,
resolves from the root and the working directory of PID 1, as the kernel's own threads resolve
theirs, and not from those of the task that ran `spawn` or called `thread.run`: `io.open`,
`require`, `lunatik.runtime`, the signature of a script they load, `data.load`, `fsnotify`'s `mark`,
`bpf`'s maps and an `AF_UNIX` socket's `bind`, `connect` and `send` by pathname all do. On 7.3, once
PID 1 stops sharing its root and working directory, by `unshare(CLONE_FS)` or `CLONE_NEWNS`, the
kernel resolves every path of a kernel thread in an empty filesystem, its own lookups included, and
none is found.

## lunatic

```Shell
usage: lunatic [options] [filenames]
```

`lunatic` is `luac` built with the host compiler from the same `lua/` sources and configuration
as `lunatik.ko`, so its chunks match the kernel's opcode set and integer-only number format;
chunks from the distribution `luac` are rejected by the kernel. The options are `luac`'s
(`-l` list, <code>-o</code> output, `-p` parse only, `-s` strip debug information, `-v` version) plus
`-e big|little`, the byte order of the target when it is not the host's, and `lunatik compile` runs
it with the same arguments.

A chunk is installed and run under the usual `.lua` name; the kernel detects it by its signature.
Several inputs make one chunk that runs them in order, as with `luac`, so compile one file per
call. `-s` drops the source name and the line numbers, so a stripped chunk reports an error as
`?:?: ...`; keep the full chunk while developing:

```Shell
lunatik compile -o hello.luac hello.lua
sudo install -m 0644 hello.luac /lib/modules/lua/hello.lua
sudo lunatik run hello
```

`sudo make install BYTECODE=1`, after `make`, installs the kernel Lua libraries and the examples as stripped chunks
instead of source, so an error raised from one of them reads `?:?:`. `crater.class` stays source, since the CLI's Lua reads
it too.

## A locked-down kernel

A kernel [locked down](https://man7.org/linux/man-pages/man7/kernel_lockdown.7.html), at `integrity` or
at `confidentiality`, loads no module it did not verify, and Lunatik runs no Lua from userspace that
the kernel did not verify. A script is verified when `<script>.lua.p7s`, beside `<script>.lua`, holds
a detached PKCS#7 signature of its bytes, source or chunk, by a key of the kernel's built-in or
secondary keyring, where the kernel looks for the key of a module.

Whoever holds the key that signs Lunatik's modules signs the scripts too, after each install, since an
install replaces the scripts and signs none. Every script a runtime loads needs its signature, Lunatik's
own among them:

```Shell
SIGN=/lib/modules/$(uname -r)/build/scripts/sign-file
sudo find /lib/modules/lua -name '*.lua' -exec $SIGN -d sha512 signing_key.pem signing_key.x509 {} \;
```

What the kernel did not verify is refused, and a line in the kernel log names it:

* a script, run by name or loaded by `require`, `loadfile` or `dofile`, fails to load with `cannot
  verify <path>: <errno name>`: `ENODATA` with no signature, `ENOKEY` with one by a key the kernel does
  not hold, `EKEYREJECTED` with one of other bytes. On a kernel built without
  `CONFIG_SYSTEM_DATA_VERIFICATION`, which `CONFIG_MODULE_SIG` selects, it is `EOPNOTSUPP` for every
  script;
* a line of the REPL and the chunk of `-e`, which come from no file, fail with `lunatik: Operation not
  permitted`. The other commands work as on any kernel.

`lunatik.lockeddown()` tells a script whether the kernel is locked down. On a kernel that is not, a
script loads with no signature, or with one the kernel does not accept.

Three limits:

* a signature covers a script's bytes, neither its name nor its version: a signed script runs under
  whatever name it is installed as, and an older signed copy stays verified;
* `load` verifies nothing, so a verified script answers for the Lua it loads with it, or decrypts with
  `darken`;
* what was loaded before a lockdown at run time, through `/sys/kernel/security/lockdown`, stays loaded.

## Program files

Program files and their compiler are experimental: what this section and the next describe may
change in a minor release, as [Compiling Lua to eBPF](https://luainkernel.github.io/luaebpf/topics/08-luaebpf.md.html) says.

`lunatik bpf` compiles a **program file** into a BPF ELF object, `<program>` with `.lua` replaced
by `.o` unless `-o` names another, so `filter.bpf.lua` becomes `filter.bpf.o`. `lunatic` compiles
the file, and its body is compile-time Lua: it runs once, here, from that bytecode in the CLI's Lua,
so it computes as the kernel would, and hands the functions it declares to a program constructor.
Those functions are the program: their bytecode is compiled to eBPF and held to the subset the
verifier can check. Anything outside it is an error naming the Lua file and line, and no object is
written.

```Shell
lunatik bpf filter.bpf.lua
```

A program that [calls a kernel Lua runtime](https://luainkernel.github.io/luaebpf/topics/08-luaebpf.md.html#calls-into-a-kernel-lua-runtime), named
by `lunatik.runtime`, runs the interpreter on the packet path at each call, so `lunatik bpf` prints
on stdout a line per call it compiled, `<file>:<line>: calls the runtime '<name>'`, and nothing for
a file with none.

`lunatik run` is what loads and attaches the object: see [Compiled programs](#compiled-programs).

The object is compiled for the kernel `lunatik.config` describes, which `make` writes from the tree
it builds the modules against: that kernel's version and whether it reads a word at any address
decide what a program may emit, and its byte order is the object's. The types a program reads, its
context's struct and any layout `bpf.vmlinux` answers, come from that kernel's BTF:
`/sys/kernel/btf/vmlinux` unless `--btf` names a raw BTF file, the bytes that path serves. The
kernel scripts the body requires, its `linux.*` tables among them, the `linux.bpf` the compiler
reads the stack limit from, the `linux.limits` it reads the largest `int` from for a `for` whose
bound the program computes, and the `linux.ratelimit` it reads the rate limit of a stop's line
from, come from `/lib/modules/lua/` unless `--scripts` names another directory
laid out as that one; a module that directory lacks is not found, and is not read from
`/lib/modules/lua/`.

A build host compiles for the kernel an image ships in three steps:

1. it builds Lunatik against that kernel's tree, so `make` writes that kernel's
   `autogen/lunatik/config.lua`;
2. it dumps the `.BTF` section of the image's `vmlinux` with an `objcopy` that reads the image's
   architecture, the first command below;
3. it compiles with that `autogen/lunatik/config.lua` ahead of the one `make install` links into its
   Lua path, with that BTF, and with the image's `/lib/modules/lua/` as its build stages it, which
   holds the `linux.*` tables of that kernel, the second command.

```Shell
objcopy --dump-section .BTF=vmlinux.btf vmlinux /dev/null
LUA_PATH="$PWD/autogen/?.lua;;" lunatik bpf --btf=vmlinux.btf --scripts=staging/lib/modules/lua \
  filter.bpf.lua
```

The image then only loads the object.

A BTF of the other byte order than the object's is refused, naming both, since it describes another
kernel: the build host's own, read by default, in a compile for a kernel of the other order.

`require` in the body finds the compile-time modules first, `bpf.xdp`, `bpf.tc`, `bpf.map`, which
declares a map rather than opening the kernel's, `bpf.vmlinux`, which reads a struct's layout from the
kernel's BTF, and `lunatik`, which names a runtime rather than starting one, then the compiler's own
`luaebpf` modules, then the kernel scripts, under
`/lib/modules/lua/` or the directory `--scripts` names, whose modules `lunatic` compiles as it does
the program file, installed as source or, with `BYTECODE=1`, as chunks. It finds nothing else the
CLI's Lua would, so a Lua or C module the host installs never stands in for a kernel script.
`10 / 4` is `2` in the body as in the kernel; the CLI's libraries can still return a float, as
`math.sqrt` does, and one reaching a compiled function is refused at the line that reaches it.

## Compiled programs

When `/usr/local/lib/bpf/luaebpf/<script>.bpf.o` exists, the object compiled from
`<script>.bpf.lua`, `lunatik run --dev=<ifname> [--dev=<ifname>]... <script>`:

1. takes down what a previous run of the script left under `/sys/fs/bpf/lunatik/<script>/`, then
   creates the maps the program file declares and pins each there under its name, beside
   `luaebpf_errors`, the map a program that may stop counts its errors in, and
   `luaebpf_errors-lines`, the lines of their places;
2. starts the runtime for `<script>.lua`, when there is one, whose script opens those maps by that
   path;
3. attaches every program the object declares to each device named, an XDP program to the device and
   a TC one to its tcx ingress or egress, and pins each link at
   `/sys/fs/bpf/lunatik/<script>/<program>-<device>-link`, which keeps the program attached once
   the command has exited. bpffs refuses a dot in a name, so the pin spells each dot of the
   device's name `%`, and the suffix takes a hyphen, which no map name carries.

```
  sudo lunatik run --dev=eth0 filter

  /usr/local/lib/bpf/luaebpf/filter.bpf.o  /lib/modules/lua/filter.lua
             |                             the kernel script, if any
             | 1. open the object                       |
             | 2. remove what a previous run pinned     |
             | 3. load: create each map, then the       |
             |    verifier checks each program; if it   |
             |    refuses one, its log, quoting the     |
             |    Lua line, and exit 1; then pin the    |
             |    maps                                  |
             v                                          |
  /sys/fs/bpf/lunatik/filter/counts                     |
             ^                                          | 4. the runtime
             |   bpf.map opens it by that path          |    starts; its
             +------------------------------------------+    body runs
             |
             | 5. attach each program to eth0, an XDP program to the
             |    device, a TC one to its tcx ingress or egress, and pin
             |    its link at /sys/fs/bpf/lunatik/filter/<program>-eth0-link
             v
  the command exits; the pinned link keeps the program on eth0

  a step that fails undoes the steps before it, and the command exits 1

  sudo lunatik stop filter
     detaches each link, stops the runtime, removes the pins
```

The maps exist before the script opens them, and the programs attach once the runtime is up. A
failure at any step undoes the steps before it and exits 1 with that step's message, the verifier's
own log when the kernel rejects a program, which quotes the Lua line; libbpf's own warnings, which
name what failed where the kernel logs nothing, print on stderr before it. Once attached, a program
returns its error verdict for a packet it cannot compute, `XDP_ABORTED` or `TC_ACT_SHOT` where it
names none, which drop the packet, logs the error Lua raises there to the kernel's trace ring and
counts the stop at its line, which `lunatik bpf --errors <script>` reports, as
[When a program cannot be compiled or computed](https://luainkernel.github.io/luaebpf/topics/08-luaebpf.md.html#when-a-program-cannot-be-compiled-or-computed)
says. `lunatik stop <script>`
runs it backwards: it detaches each link, stops the runtime and removes the pins, the root and each
directory above it the root leaves empty. Whether there is a runtime to stop is the driver's answer
and not the installed files', so a stop takes down the runtime of a script whose `<script>.lua` was
removed under its run. A root holds pins and nothing else, so a stop of a name that only parents
other scripts' roots leaves them alone. A root is a directory, so a name that spells a pin of
another script's root, `filter/counts` for the map `counts` of `filter`, has none: its run fails, and
its stop reaches no root, so the pin stays. `lunatik unload`, and `reload` and `test` with it, detaches
every link under `/sys/fs/bpf/lunatik/` and removes the tree before it stops the runtimes, so no
program outlives it, not even one with no runtime to stop.

A run of a script that is already running is refused before anything is touched. A script with an
object and no `<script>.lua` runs the program alone, with no runtime: it takes no `--context` and no
`--percpu`, and with no runtime to refuse it, a second run redeploys it. Its run and its stop write
nothing to `/dev/lunatik` and load no module, so a program of it that calls the runtime loads only
where `lunatik load` has loaded the module that registers the call. `--dev` is required where
there is an object and refused where there is none, both exiting 2 with the usage. A name with a
dot has no root, since bpffs refuses the dot, and neither has one with an empty component, a leading
or a doubled `/`, which would spell the root of a run registered under the other spelling: its run
is refused, and its stop reaches no root. A TC program needs a libbpf
of 1.3.0 or later, where tcx begins; below it `run` refuses with `tcx needs libbpf 1.3.0`.

```Shell
sudo lunatik bpf -o /usr/local/lib/bpf/luaebpf/filter.bpf.o filter.bpf.lua
sudo lunatik run --dev=eth0 filter
sudo lunatik stop filter
```

`sudo make install` compiles every program file of `examples/` and `tests/`, but the `luaebpf`
suite's, whose cases compile their own, where the kernel publishes the BTF the compiler reads, and
puts the object at the path of the script it belongs to under `/usr/local/lib/bpf/luaebpf/`,
`LUAEBPF_OBJECTS_INSTALL_PATH` in the `Makefile`; it first removes what its previous run put under
`examples/` and `tests/` there, so an object it does not compile again does not stay. Neither the
program file nor the object goes under `/lib/modules/lua/`: the body runs on the host, `lunatik run`
loads the object, and the kernel's `require` reads neither.

### The devices of a run

`--dev` is given once for each device, and naming one twice exits 2 with the usage. The run loads the
object once, so every device runs the same programs over one set of maps, and a value written into a
map is seen on all of them. A failure on any device undoes the whole run.

`lunatik attach` and `lunatik detach` change the devices of a running script and leave its runtime, its
maps and its other devices alone; neither takes a `--context` or a `--percpu`:

```Shell
sudo lunatik run --dev=eth0 --dev=eth1 filter
sudo lunatik attach --dev=eth2 filter
sudo lunatik detach --dev=eth0 filter
```

`attach` attaches the programs the run loaded, not the object as it is now on disk. A device the run
holds already is refused with `<script> is already running on <ifname>`, and a failure takes back the
links that command made and leaves the others. `detach` finds a device by the name its link was pinned
under, so it also takes off one that has left the host, which the run holds until then. A device the
run does not hold is refused with `<script> is not running on <ifname>`, and a detach of every device
it holds, which is what `lunatik stop` is for, with
`detach would leave <script> on no device; lunatik stop takes it down`, both before anything is
detached. A script whose compiled program runs nowhere is refused by both with
`<script> is not running on any device`. Each of these refusals exits 1.

### The place of a program

A device's tcx ingress and egress each run their programs in a chain, one after the other, up to the
first that returns a verdict other than `UNSPEC`. `run` and `attach` put a script's TC programs last on
each device they name, or where one of these options says:

* `--first`: before every program on the chain;
* `--before=<script>`: before the first program another running script attached there;
* `--after=<script>`: after the last one it attached there.

```Shell
sudo lunatik run --dev=eth0 --first marker
sudo lunatik run --dev=eth0 filter
sudo lunatik run --dev=eth0 --before=filter counter   # marker, counter, filter
```

The programs of one script keep the order its file declares them in. The kernel keeps the chain and
Lunatik no record of the places: a program attached first stays first while others attach with no place,
or after it, and while any detaches, until a later command asks for the first place or for one before
it. A script stopped and run again takes the place its new run names.

More than one of the three options, one for a script with no compiled program and a script placed beside
itself each exit 2 with the usage. The script a place names has to have its own compiled program running,
or the command exits 1 with `<script> has no compiled program running` before anything is touched. The
other failures come at the attach, so the command exits 1 and takes back what it attached:

* `couldn't attach <script>: <other script> has no program at <ifname>'s tcx ingress or egress`;
* `couldn't attach <program>: an XDP program takes no place`;
* `couldn't attach <program>: No such file or directory`, from the kernel, where the program is at the
  other hook, ingress or egress, than those of the script the place names.

