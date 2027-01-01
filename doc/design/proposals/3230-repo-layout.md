# The layout of Lunatik, luaebpf, crater and the harness

A proposal for #3230, from the default branches on 2027-01-01: Lunatik at `de795310`, luaebpf at
`8e7b7c1`, crater at `c5e8775`, the harness at `6d15526`. It moves no file, and no move in it was
built.

## The proposal

| Decision | Repository | Move | Recommended |
|----------|------------|------|-------------|
| D1 | Lunatik | the core leaves the root for `src/` and `include/` | yes |
| D2 | luaebpf | the compiler leaves the root for `src/` | yes |
| D3 | Lunatik | the generated site leaves `doc/` for `site/` | yes |
| D4 | crater | the generator's `autogen/` becomes `generator/` | yes |
| D5 | harness | no path moves, and the index of its scripts sorts them by kind | yes |

No recommended move changes a file that Lunatik or luaebpf installs. The directories each repository
is left with, the dot ones aside:

| Repository | Its own | Submodules |
|------------|---------|------------|
| Lunatik | `bin/` `doc/` `examples/` `include/` `lib/` `src/` `tests/` `tools/` | `crater/` `harness/` `klibc/` `lua/` `luac/` `luaebpf/` |
| luaebpf | `bin/` `doc/` `lib/` `src/` `tests/` | `crater/` `harness/` `lua/` `luac/` |
| crater | `doc/` `generator/` `lib/` `lunatic/` `tests/` | `harness/` |
| harness | `tools/`, as it is | none |

The names, in one sense in every repository:

| Name | What it holds | What breaks it at the commits above |
|------|---------------|-------------------------------------|
| `lib/` | the modules other Lua asks for with `require`, and what installs among them: a kernel script in Lunatik, a program file in luaebpf, either or a command in crater | nothing |
| `src/` | the repository's own program: Lunatik's core, luaebpf's compiler | both sit at the root |
| `include/` | the headers a C file is compiled against | Lunatik's own headers sit at the root |
| `bin/` | the host commands and what only they require | nothing |
| `tests/` | the test suite | nothing |
| `tools/` | maintenance scripts, and in `tools/checks/` the repository's checks | nothing |
| `doc/` | documentation written by hand | Lunatik's generated site is in it too, and crater's holds the site's template |
| `site/` | the site LDoc generates, ignored by git | only luaebpf has it |
| `autogen/` | what a build generates, ignored by git | crater's holds what the generator reads |

## D1. Lunatik's core leaves the root

The root holds 43 entries besides the dot files, and 18 of them are the core's C files and headers.
Nothing there tells the headers a binding includes from the two only the core does, `lunatik_core.h`
and `lunatik_defer.h`, and `include/` holds the C library's headers and not `lunatik.h`. The build
writes `lunatik_sym.h` and `lunatik_prefix.h` between the sources. `driver.lua` sits at the root
although it installs as `lunatik/driver`, which is `lib/lunatik/`, and `gensymbols.sh` is run by two
Makefile rules alone.

```
include/              the headers it holds today, lunatik.h, lunatik_{conf,cfi,lock,fs,val,percpu}.h
                      and the generated lunatik_prefix.h
src/                  lunatik_{aux,core,defer,fs,libgcc,obj,percpu,run,val}.c, lunatik_core.h,
                      lunatik_defer.h and the generated lunatik_sym.h
lib/lunatik/driver.lua
tools/gensymbols.sh
```

- A) The tree above. The root goes from 43 entries to 24.
- B) The same, with `core/` in place of `src/`.
- C) Only `driver.lua` and `gensymbols.sh` move.
- D) Leave it.

What A costs:

- 25 files outside the C sources and the design notes name a core file: `Kbuild`, `Makefile`,
  `config.ld`, `.gitignore`, `AGENTS.md`, `doc/capi.md`, the new-binding skill, five rules, nine
  checks and four tests.
- `code=` of `.agents/harness.conf` and five checks, `blast-radius.sh`, `core-helper.sh`,
  `core-subject.sh`, `modules.sh` and `recursion.sh`, have to change with the move: they know a core
  file by its place at the root, and would go on passing while seeing none. `layout.sh` needs the
  path of `lunatik_libgcc.c`, and a Layout row for `src/`. `libc-only.sh` refuses a `lunatik_` name
  in `include/`, so it has to skip Lunatik's own headers.
- #2909, #3232 and the draft #512 edit core files. Git follows a rename on a rebase.
- A binding built outside the tree with the flags of `doc/capi.md` compiles unchanged, since
  `-I$(LUNATIK)/include` is one of them. One that passes `-I$(LUNATIK)` alone stops finding
  `lunatik.h`.
- [openwrt_feed](https://github.com/luainkernel/openwrt_feed), read at `1b8f792`, which builds
  v4.4.1, installs `driver.lua`, runs `./gensymbols.sh` and ships `lunatik_run.ko` by path, the last
  of which moves under `src/` in the build tree. Its next version has to follow.

B costs what A does. C costs the `Makefile`, `AGENTS.md`, the tree rule and the same feed.

Recommendation: A. Over B, `src/` is the name luaebpf's compiler takes in D2, and the one
lttng-modules has beside its `include/`. Over C and D, it takes out of the root the 18 files that
crowd it, and separates a binding's headers from the core's own.

## D2. luaebpf's compiler leaves the root

The root holds 39 entries besides the dot files: 20 Lua modules of the package, `loader.c` and
`bytecode.c`, beside `emit/`, which is part of the same package. `make install` takes `*.lua` from
the root, so any Lua file put there ships with the compiler.

- A) `src/` holds the modules, `emit/`, `loader.c` and `bytecode.c`. The root goes from 39 entries
  to 17.
- B) The same in `luaebpf/`, the package's name, as Teal and MoonScript do.
- C) Leave it.

What A costs: the Makefile's rules and install, five entries of `config.ld`, `code=` and `host=` of
`.agents/harness.conf`, the step of `build.yml` that lists what an install holds, `AGENTS.md`, the
luaebpf rule, two design notes and `tests/README.md`. The draft luainkernel/luaebpf#333 edits
`writer.lua` and `emit/`. Lunatik calls luaebpf's Makefile and reads no path of the compiler, so it
takes the move with its next mount move and edits nothing.

Recommendation: A. Over B, Lunatik's checkout would show `luaebpf/luaebpf/`, a directory named as the
one that holds it, which `harness/.agents/rules/design.md` refuses. Over C, the root says which files
are the compiler, and a stray Lua file no longer ships.

## D3. Lunatik's generated site leaves `doc/`

`doc/` holds `capi.md`, `guide/` and `design/`, and LDoc writes its output into it too. `.gitignore`
ignores `doc/*` and admits the sources back with five lines, so git ignores a new page anywhere else
under `doc/`. luaebpf writes its site to `site/`.

- A) LDoc writes to `site/`.
- B) Leave it.

What A costs: `dir` in `config.ld`, the `doc-site` rule, `doc.yml`, `.gitignore`, the `doc/` row of
`AGENTS.md` and the tree rule. `doc/.tags` and `doc/.releases` stay, since crater's template reads
them there. `doc.yml` builds each release with master's Makefile and that release's `config.ld`,
which says `dir = 'doc'`, so `doc-site` passes `ldoc -d site`, which wins over it. The pages keep
their addresses. The raw `capi.md`, `guide/` and `design/` stop being published, since `doc.yml`
deploys `doc/` whole, at the root, under each version and under `master/`: no page of the site or of
the other three repositories links them, and keeping them takes a copy step in `doc.yml`. #980, #984
and #985 edit the module list of `config.ld`.

Recommendation: A. Over B, `doc/` holds only what is written by hand, and the two repositories that
build a site write it under one name.

## D4. crater's generator gives up the name of its output

In Lunatik and luaebpf `autogen/` is build output that git ignores. In crater it is source written by
hand, `specs.lua`, where a constant is added, among it, and `autogen.lua`, the script that reads it,
sits at the root.

- A) `generator/` holds `autogen.lua`, `specs.lua`, `lists.lua`, `ldoc.lua` and `Kbuild`.
- B) Leave it.

What A costs: in crater, its workflow, `specs=` of `.agents/harness.conf`, `AGENTS.md`, its test
list and the scripts themselves. In luaebpf, the Makefile, `AGENTS.md` and a design note. In
Lunatik, the Makefile, `AGENTS.md`, three rules, `tests/linux/run.sh`, `tools/checks/modules.sh`
with its case, `cases/crater.sh`, and five design notes. In the harness, the message of
`hardcoded.sh` and two case fixtures. `modules.sh` reads `autogen/specs.lua` inside the mount of
crater, and refuses a mount where it cannot read it, so it has to name `generator/specs.lua` in the
commit that moves the mount. The move takes a release of crater, then a mount move in each of the
other two, whose Makefile changes in the same commit. No release of Lunatik mounts crater yet, but
one cut before step 8 would mount a crater that still has `autogen/`, so `doc-stubs` has to keep
that path for such a release.

Recommendation: A. Over B, `autogen/` means one thing in the three repositories, and the directory a
constant is added to no longer has the name of the one a build overwrites.

## D5. The harness's scripts

`tools/checks/` holds 140 files of several kinds beside `cases/`: 35 hooks that Claude Code runs, 16
libraries that other scripts source, the checks that `pre-commit` and CI run, and the git hooks.
Seven more hooks are in `.claude/hooks/`. `tools/checks/cases/` holds their cases and those of
scripts elsewhere: 24 of its 132 `.cases` files test a script that is not in `tools/checks/`. The
index in `tools/checks.md` groups the hooks by event and puts the libraries and the checks together
under "On no event".

- A) A directory a kind: `tools/hooks/`, with those of `.claude/hooks/`, `tools/lib/`,
  `tools/checks/` and `tools/cases/`.
- B) Only the 16 libraries move, to `tools/lib/`.
- C) Leave the paths, and have `checks-index.sh` split "On no event" into libraries, git hooks and
  checks.

What A costs: 133 files of the harness outside the cases name `tools/checks`, as do 36 of Lunatik,
five of luaebpf, five of crater and any other project that mounts it. All nine open pull requests of
the harness edit `tools/checks/`. A checkout whose `settings.json` moved and whose submodule did not
runs none of the moved hooks, since Claude Code takes a hook script it cannot find for an error that
[does not block](https://code.claude.com/docs/en/hooks) (read on 2027-01-01). What B costs: every
script that sources a library, two guards of Lunatik among them, which source `commands.sh` by path.

Recommendation: C. Over A, no checkout runs without its guards between a pull and a submodule
update. Over B, a reader can tell all three kinds apart, not the libraries alone, and no script that
sources one changes.

## Left as it is

- Lunatik's `lib/`, 42 C files and headers and `Kbuild` beside 31 Lua files. The parts of a module
  sit together, as in `luanetlink.c`, `netlink.lua` and `netlink/`, and luasocket does the same in
  its `src/`. A split like luaposix's `ext/` and `lib/` moves the C files and rewrites `Kbuild`,
  `config.ld` and the `api=` key, under 10 open pull requests that edit `lib/`.
- `lib/linux/`, the stubs the site build writes: the `config.ld` of every release the site serves
  names it, and master's Makefile builds those releases.
- The submodule mounts. `git submodule update --init`, which the guide gives, fills one crater and
  one harness. A recursive clone of Lunatik holds crater, `lua` and `luac` twice and the harness four
  times, because each repository builds and checks alone. Gathering the mounts under `deps/`, as luv
  does, would change the `-I$(LUNATIK)/lua` of a binding and the harness's path in every hook.
- Lunatik's `tests/`, `examples/`, `bin/` and `tools/`: a directory a subject, and in `bin/` the two
  libraries only the CLI requires.
- luaebpf's flat `tests/`, where the suffix says what a file is, `.sh`, `.bpf.lua` or `.host.lua`;
  and its guide pages numbered 08 and 09, whose names are published addresses.
- crater's `lib/crater/`, which holds two modules for the host beside two for both sides: a directory
  for each would change the names a script requires. `tests/lib.sh`, which both suites source.
- crater's `doc/style/`, the site's template: the `config.ld` of both projects and Lunatik's
  `doc.yml` name the path, and `doc.yml` rewrites a release's `config.ld` to it.
- The harness's `.agents/`, its rules, skills and agents: a project keeps its own at the same paths
  of its tree, and its `.claude/` links into both.

## What an installed Lunatik or luaebpf shows

Nothing, for D1 to D5: the same modules, scripts and commands, at the same paths. Outside an
install, a binding built without `-I$(LUNATIK)/include` and the OpenWrt feed see D1, and a reader of
a raw file on Lunatik's site sees D3.

crater's v0.3.0, which neither project mounts at the commits above, renames `require("class")` to
`require("crater.class")`, and `struct` alike. A user sees that with the mount move that takes it,
and it is no part of this proposal.

## Steps

Each is one pull request, and each repository builds after each, which its pull request has to show.

| Step | Repository | What lands | After |
|------|------------|------------|-------|
| 1 | Lunatik | `driver.lua` and `gensymbols.sh` move (D1 A, B or C) | |
| 2 | Lunatik | the public headers move to `include/`, which `Kbuild` already searches (D1 A or B) | best after #2909 and #3232 |
| 3 | Lunatik | the core's C files move (D1 A or B) | 2, and best after #2909 |
| 4 | Lunatik | the site moves to `site/` (D3) | |
| 5 | luaebpf | the compiler moves to `src/` (D2) | |
| 6 | crater | `generator/`, and a release (D4) | |
| 7 | luaebpf | the mount of 6 and its Makefile, in one commit | 6 |
| 8 | Lunatik | both mounts of 7, its Makefile and `modules.sh`, in one commit (D4) | 7 |
| 9 | harness | the index by kind (D5) | |
| 10 | harness | `hardcoded.sh` and its fixtures name `generator/` (D4) | 8 |

Steps 7 and 8 are in that order because Lunatik hands luaebpf's Makefile its own crater, so its two
mounts move together.

## Projects compared

| Project, at the commit read | Layout | Bears on |
|-----------------------------|--------|----------|
| lttng/lttng-modules `fb89a59` | the root `Makefile` descends into `src/`, headers in `include/` | D1 |
| openzfs/zfs `767f518` | `module/`, `include/`, `lib/`, `cmd/`, `tests/`, `scripts/` | D1 |
| WireGuard/wireguard-linux-compat `3d3c92b` | the module and its tests in `src/` | D1 |
| lunarmodules/luasocket `9e5a5ef` | the C and the Lua of a module side by side in `src/` | `lib/` |
| luaposix/luaposix `3355d1d` | C in `ext/`, Lua in `lib/` | `lib/` |
| luvit/luv `f320dee` | `src/`, `tests/`, submodules in `deps/` | mounts |
| bakpakin/Fennel `d370f8d` | the compiler in `src/fennel/` | D2 |
| teal-language/tl `28b9e81`, leafo/moonscript `dc34a65` | the compiler in `teal/` and `moonscript/` | D2 |
| bpftrace/bpftrace `97f0dcf`, iovisor/ply `53cd6c4` | the compiler in `src/`, tests apart | D2 |
| libbpf/bpftool `f95a91b` | `libbpf` mounted at the root | mounts |
| bats-core/bats-core `76427d9` | `bin/` run by hand, `libexec/` by other scripts, `lib/` sourced | D5 |
| pre-commit/pre-commit-hooks `79a2c1e` | its hooks flat in one directory, tests in `tests/` | D5 |
