---
name: lunatik-cycle
description: Build, install, reload and run the Lunatik test suites and scripts, and recover from a wedged /dev/lunatik, an orphan module, stale autogen output or a vermagic mismatch. Use when building the tree, running tests, or debugging a module that will not load or unload.
---

"Build, install, test" and "Running a script" below are the authority on Lunatik's cycle, and "Before
opening a pull request" the items of that list that need the host. What any project's cycle on the
shared host follows, the lock, what was installed, a module that will not load and a crash, is
`harness/.agents/skills/host-cycle`; this skill holds Lunatik's commands and what its CLI and modules
add to it.

# Build, install, test

    sudo apt install linux-headers-$(uname -r)     # after a kernel upgrade
    make                                           # build every module
    sudo make install                              # scripts, modules, examples, tests
    sudo lunatik reload                            # reload the modules
    sudo lunatik test                              # run every suite
    sudo lunatik test <suite>                      # run one suite

Use `sudo make install`, not the partial `*_install` targets. Use `sudo lunatik reload`, never
`rmmod`: Lunatik's CLI knows the dependency order and unloads cleanly.

A Lunatik cycle takes the lock of the shared host, and the installed tree under `/lib/modules/lua` is
shared as well:

    bash harness/tools/lunatik-host sudo lunatik test
    bash harness/tools/lunatik-host bash harness/tools/watchdog.sh examples/systrack/device

## Running a script

    lunatik run [--context=softirq|hardirq] <script>   # one shot
    lunatik spawn <script>                             # in a kernel thread, always sleepable
    lunatik stop <script>
    lunatik list

Scripts are resolved under `/lib/modules/lua/`. The CLI loads the kernel modules a script needs by
itself, through `require()`. Never tell a user to `modprobe lua*` by hand.

`lunatik run`, `spawn`, `stop` and `list` exit 1 when the kernel refuses them, with `lunatik:` and
its message on stderr and nothing on stdout, and a wrong invocation exits 2 with the usage on stderr.

# Before opening a pull request

1. Lunatik's `make` is clean, with no new warnings, and a change that touches a `__percpu` pointer, or any
   other address-space annotated one, is clean under `make C=1` too
   (`harness/.agents/rules/kernel.md`);
2. `sudo make install && sudo lunatik reload && sudo lunatik test` passes;
4. every example of `examples/` that uses a binding the change touches is run, not only loaded, through the
   example's own `setup.sh` and `cleanup.sh` where it has them, and the hand-back says of each
   one whether it ran, only loaded, or was not run, and why. A loaded script that never fired
   its hook is the green build the review rule warns about. `tools/examples-run.sh` runs the installed
   ones and prints those lines:

       bash tools/checks/examples-touched.sh <changed file>... | bash tools/examples-run.sh

Item 3 is in `.agents/rules/tree.md`.

# The cycle

    make
    make C=1                 # sparse, for a change touching __percpu or another address space
    bash harness/tools/lunatik-host bash -c 'sudo make install && sudo lunatik reload && sudo lunatik test'

The lock covers install through test as one cycle. `lunatik test` runs the INSTALLED suite, so
`sudo make install` must precede it. When iterating without module changes, `bash tests/<suite>/run.sh`
skips the reload and is gentler on the device. `make scripts_install` does not install tests: after
touching `lib/` or `tests/`, run the full install, or the installed suite drifts from the tree.

A Lunatik worktree installs only after `make`: `scripts_install` needs the autogen output, and stops
there, once it has rewritten the libraries and emptied `linux/`, with the previous install's
`lunatik/`, modules, examples and tests still in place. `make install` clears each directory it writes
under `/lib/modules/lua/` before writing it, and leaves a scratch script at the top level in place.

A Lunatik tree that drops a crash guard (a checker, an `argcheck`, a name of the `guards` key of
`.agents/harness.conf`) is not installed or run on the shared host: the mount's `crash-guard.sh`
blocks it, and `CRASH_AB_OK=1` on the command records the maintainer's authorization of an
experiment.

`lunatik test` reloads the modules before the suite and unloads them when it finishes: `sudo lunatik
reload` before a direct `bash tests/<suite>/<test>.sh` afterwards, or it skips with `not loaded`.

`lunatik reload` refuses with `couldn't replace <modules>: loaded from another build` when something
still holds a module it had to replace, and no suite runs until it passes. The holder is in `lsmod`'s
`Used by` column or in `lunatik list`; stop it and reload. A module nothing names there may be held by
a loaded eBPF program that calls one of its kfuncs, which `sudo bpftool -f prog show` lists with its
pin and `sudo bpftool net show` with its tc or XDP attachment, and removing what keeps it loaded frees
it; one no program holds is pinned until a reboot, which is the maintainer's.

A scratch script under `/lib/modules/lua` is copied in with `sudo cp` and its size read before it
runs, since `lunatik run` of an empty script exits 0 and prints nothing; remove it right after.

Each example a change touches is driven by its `stimulus.sh`, through `tools/examples-run.sh`, as the user
and after the install, in the same cycle or in one of its own. One run by hand goes through
`sudo bash harness/tools/watchdog.sh examples/<script> [spawn | [--context=softirq|hardirq] [--percpu]]`,
which stops it if the host loses the connectivity it had; an example that returns a thread body takes
`spawn` there, or its function is never called. `example-guard.sh` refuses a bare `lunatik run` or
`spawn` of an example, and `NETWORK_LOSS_OK=1` as a prefix of the `lunatik` call runs one bare on a machine whose
connectivity is expendable.

# When a test fails

A failure of Lunatik's suite is read as `harness/.agents/rules/tests.md` says, the journal first:

    bash harness/tools/journal.sh "nl80211_station: added"      # tests/nl80211: every unit, 3 s around the last match; adm or sudo

Read which of the prints of a test of `tests/` came out and which did not, then what NetworkManager, networkd,
wpa_supplicant or udev did to the interface, the device or the file in that window; the errno the
KTAP line carries is then matched to the kernel function that returns it on the path between the
last print and the missing one. The hand-back names that mechanism, or carries the failure as a
hypothesis with what was not captured; `harness/tools/checks/untraced.sh` refuses the word that skips both.

# One operation at a time

The lunatik operations that never run at once (the host-cycle skill, *One cycle at a time*) are
`test`, `run`, `reload` and a suite's run.sh. Before starting one:

    ps -eo pid,stat,cmd | grep -E 'lua5\.5.*[l]unatik|[[]lunatik]'   # any D state = wedged

`lunatik-lock.sh` looks for the same processes before a shell call and refuses the second operation;
`LUNATIK_LOCK_OK=1` on the command overrides it once what it lists is known to be stale.

# What the shared host does

`lunatik reload` cannot replace a module while something still holds it, and `make install` writes
the new file beside the one still loaded. After loading, `reload` compares each loaded module's
`srcversion` with the installed file's and refuses with `couldn't replace <modules>: loaded from
another build`, which stops `lunatik test` before the suite; `lunatik status` names the same
modules. `harness/tools/lunatik-host` refuses a cycle on a host pinned that way, reading through
`harness/tools/checks/pinned.sh` the references a module keeps past its holders once `lunatik_run` is
gone, and names the cycle that leaves the host so. Those references count an eBPF program that calls
the module's kfunc too, which an example's pin left behind keeps loaded, as `examples/sniclassify`'s
did on 2026-11-17 (#2670), and `LUNATIK_PINNED_OK=1` runs a recovery that knows what it holds. It also
names a process a cycle leaves running, an orphan in its cgroup started after the command: a `socat
...,fork` stopped with `kill $!` keeps the child it forked for a connection, and a child whose peer
sat in a namespace the cycle deleted holds its socket open for good, a page of a veth's XDP
`page_pool` among what it keeps.

After a kernel upgrade, Lunatik reinstalls the headers, runs `make clean && make` and reinstalls
before the next `reload`. Its eBPF modules also need the running kernel's BTF at build time, `sudo
make btf_install` before `make`, or they load without their kfunc, logging `missing module BTF`, and
every BPF program that calls it fails to load; and the `bpftool` wrapper needs
`linux-tools-$(uname -r)`, or every BPF program fails to load. `examples/filter` and
`examples/sniclassify` load the objects `make ebpf` builds in the checkout, which `make` does not:
run from a worktree without them, filter fails its attach and sniclassify its setup, and the run
measures nothing.

`lunatik reload` unloads only the modules the installed CLI lists. A module loaded from another
branch's install escapes it and pins the core: `rmmod` reports `Module lunatik is in use by ...`
while `lunatik list` is empty. Diff `lsmod` against the installed `lunatik/config.lua` to find the
orphan and `rmmod` it — the one case where a manual `rmmod` is the fix.

Lunatik's autogen output (`autogen/linux/*.lua`, `autogen/.config`, `autogen/.stamp`) is untracked
build state and does not follow a branch switch. The symptom is a runtime `attempt to index a nil
value` on a `linux.*` constant, not a build error. Regenerate cleanly with `rm -f autogen/.stamp &&
make`: the stamp's recipe clears `autogen/linux/*.lua` itself.

# When something will not load or unload

The recovery paths of Lunatik are under "What the shared host does" above, and those of any project
in the host-cycle skill: the orphan module that escapes `lunatik reload`, the stale autogen output after
a branch switch, the pinned core, the vermagic mismatch after a kernel upgrade. Match the symptom there
before improvising.

Normal readings, not leaks: an idle Lunatik module's `refcnt` counts one pin per state that required
it, held until that state's `lua_close`; one per live object of its classes, released with the object
however many states hold it, a running kernel thread keeping its thread object live; one per state
where a clone created the class's metatables without a require; and one per module that links its
symbols. Right after `lunatik reload`, the driver runtime gives luadevice=2 (driver.lua's require
and the driver's own device object), luathread=1 (the require from `lunatik.runner`) and
lualinux=0 (the driver requires nothing from it). `/sys/module/X/holders` lists only the last
kind; `refcnt` is the complete in-degree.

# A wedged device: before and after the reboot

A `lunatik` process in D state does not come back, and the reboot that clears it is the
maintainer's call (the host-cycle skill), for `/dev/lunatik` as for any device. Before asking for
it:

    # a lunatik process in D state
    ps -eo pid,stat,etime,cmd | awk '$2 ~ /D/'          # confirm, and note the PID
    bash harness/tools/prereboot.sh                      # oops, modules and holders, D-state processes, every session's /tmp

Then write down (memory or scratch) which tree `make install` last ran from and its HEAD, the
suites not yet run, and the branches whose tests were interrupted. Run no further `lunatik`
command; the D-state child cannot be killed and every new one queues behind it. A module pinned
past `lunatik reload` takes the same capture before its reboot is asked for.

After the reboot of a Lunatik host, in this order:

    uname -r                                             # a kernel upgrade may have come with it
    journalctl -k -b -1 -o cat > scratch/oops-$(date +%F).txt   # if the capture was missed
    sudo apt install linux-headers-$(uname -r) linux-tools-$(uname -r)
    git worktree prune                                   # scratch worktrees under /tmp are gone
    ls scratch/reboot-*/tmp                              # what each session kept under /tmp
    git worktree add <scratch>/w<name> <ref> && git -C <scratch>/w<name> submodule update --init
    make clean && sudo make btf_install && make && sudo make install && sudo lunatik reload
    sudo lunatik test <the suite that oopsed>            # twice

A second oops of Lunatik's suite is the bug, traced from `scratch/oops-*.txt`; a clean pair means the trigger
was state the reboot cleared, reported as untraced. Then the pending list, in the order the
branches stack.

