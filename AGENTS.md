# Working on Lunatik

This file holds what speaks of Lunatik alone, under the section names of `harness/AGENTS.md`, which
binds here as this file does: the harness Lunatik shares with luaebpf, mounted at `harness/` with its
rules, skills and checks.

In Lunatik, two rules outrank everything else in this document:

1. **Verify, do not assume**, as `harness/AGENTS.md` states it. How the Lua the kernel runs behaves
   is read the same way, in the `_KERNEL`
   arms of `lua/` and in `lunatik_conf.h`, never in upstream Lua's defaults: #2556 was filed on how
   upstream Lua converts a float, a value the kernel's Lua cannot hold.
2. **Know your execution context.** Code that may sleep must not run from softirq or hardirq context.
   See "Execution contexts" in `harness/.agents/rules/kernel.md` and `.agents/rules/lunatik-kernel.md`.

## Layout

| Path | What lives there |
|------|------------------|
| `lunatik_*.c`, `include/lunatik.h` | core runtime, object model, C API |
| `lua/` | the Lua fork (luainkernel/lua) |
| `luac/` | the luac fork (luainkernel/luac) |
| `klibc/` | the klibc fork (luainkernel/klibc) |
| `include/` | the headers of Lunatik a binding includes, `lunatik*.h`, and the C library headers the kernel's Lua includes, written over the kernel's headers and klibc's setjmp |
| `lib/lua*.c` | kernel modules, one `.ko` each, exposing a Lua module |
| `lib/*.lua`, `lib/*/*.lua` | kernel side Lua libraries, installed to `/lib/modules/lua/` |
| `autogen/` | what the build generates and git ignores: the `linux.*` constant tables, from the kernel headers, and `lunatik.config` |
| `lib/lunatik/driver.lua` | the script of the runtime `lunatik_run.ko` creates for the `/dev/lunatik` driver, installed as `lunatik/driver` |
| `bin/` | the host side: the CLI, `bin/lunatik`, which talks to the kernel through `/dev/lunatik`, and what it builds or loads, installed where the host finds it |
| `tests/` | KTAP integration tests, one directory per suite |
| `examples/` | example kernel scripts |
| `tools/` | Lunatik's own maintenance scripts, and its checks in `tools/checks/`, which `.agents/rules/lunatik-checks.md` describes |
| `harness/` | the harness (luainkernel/harness), a submodule; it runs on the host, in a session and in CI, and installs nowhere |
| `crater/` | what Lunatik and luaebpf share (luainkernel/crater), a submodule: `crater.class` and `crater.struct`, installed from its `lib/`, `crater.command` and `crater.shell`, the host's alone, the rule that builds `lunatic`, the site's style, `crater/doc/style/`, and the list the `linux.*` tables are generated from, `crater/generator/specs.lua`, where a constant is added |
| `luaebpf/` | the Lua to eBPF compiler (luainkernel/luaebpf), mounted as a submodule and built and installed by its own Makefile, which this tree's calls |
| `.agents/` | Lunatik's own skills, its host cycle (lunatik-cycle), a new binding and a new test suite, its rules for a kind of file, and the `harness.conf` the mount's scripts read |
| `.claude/` | Claude Code's wiring of both trees, which runs Lunatik's own guards, `example-guard.sh` and `consumers-guard.sh` |
| `.github/` | the CI workflows |
| `doc/` | all documentation: the guide pages (`doc/guide/`), the hand written C API reference (`doc/capi.md`), and design notes (`doc/design/`); LDoc writes the site into `site/`, which git ignores |
| `doc/design/` | design notes for work in progress: gap analysis, proposed APIs, verified kernel references, test strategy |

The rows of `lua/`, `luac/`, `klibc/`, `crater/` and `luaebpf/` in full, and the paragraphs on where
documentation, code and a definition live and install: `.agents/rules/tree.md`.

## Build, install, test

"Build, install, test" and "Running a script": the lunatik-cycle skill, `.agents/skills/lunatik-cycle/SKILL.md`.

## Execution contexts

"Execution contexts": `harness/.agents/rules/kernel.md`, and those of Lunatik's runtimes and "Kernel
threads": `.agents/rules/lunatik-kernel.md`.

## Releases

Where the tree declares a release, the name it takes and the site it builds: `.agents/rules/release.md`.

## Deciding what to change

The kernel's own answer and the hazards a change refuses: `harness/.agents/rules/kernel.md`; code
another project wrote, and the guards and refusals of Lunatik's core and its bindings:
`.agents/rules/lunatik-kernel.md`.

The consumers a need is read in are the clones that `LUNATIK_CONSUMERS` lists.

## Patches and commits

The bullet on a C binding and a move of the compiler's mount: `.agents/rules/tree.md`.

## Before opening a pull request

Items 1, 2 and 4: the lunatik-cycle skill. Item 3: `.agents/rules/tree.md`.

