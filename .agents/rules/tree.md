---
paths:
  - "**/lua/**"
  - "**/luac/**"
  - "**/klibc/**"
  - "**/crater/**"
  - "**/luaebpf/**"
  - "**/include/**"
  - "**/lib/**"
  - "**/bin/**"
  - "**/tests/**"
  - "**/examples/**"
  - "**/autogen/**"
  - "**/doc/**"
  - "**/config.ld"
  - "**/Makefile"
  - "**/Kbuild"
  - "**/lunatik*.c"
  - "**/lunatik*.h"
---

# The tree of Lunatik

What the Layout table of Lunatik's AGENTS.md leaves out of its rows, and where a file of Lunatik lives,
installs and is documented, beside `harness/.agents/rules/design.md`, *Where a file goes*.

## Layout

The rows of the table that Lunatik's AGENTS.md shortens to a phrase, in full:

* `include/`: the headers of Lunatik a binding includes, `lunatik*.h`, the generated `lunatik_prefix.h` among them, and the C library headers the kernel's Lua includes, which declare only the C library's APIs, under their own signatures, as `tools/checks/libc-only.sh` checks and, where it cannot tell, the review
* `lua/`: the Lua fork (luainkernel/lua): upstream's git mirror plus the `_KERNEL` patch, which adapts Lua to the kernel and gives the VM no behaviour upstream's lacks, modifying only, `#ifndef _KERNEL` with upstream first; code the kernel side needs is added on the Lunatik side, `luac/` included, never to the fork
* `luac/`: the luac fork (luainkernel/luac): the release tarball's `luac.c`, which the git mirror does not carry, plus the `_KERNEL` patch; a bump is an "update to Lua x.y.z" commit made from the tarball
* `klibc/`: the klibc fork (luainkernel/klibc): upstream's tags mirrored, and per release a `klibc-x.y.z-kernel` branch, upstream's tag plus Lunatik's two setjmp patches (arm64 saves x18, x86_64 returns through the retpoline and rethunk thunks), which the fork's `lunatik` branch follows; the tree links only each architecture's `setjmp.S`, `archsetjmp.h` and `archconfig.h` and libgcc's 64-bit division helpers, so a bump is read against those files
* `crater/`: what Lunatik and luaebpf share (luainkernel/crater), which luaebpf mounts too: the generator of the `linux.*` tables and its list of constants, `crater.class`, `crater.struct`, the rule that builds `lunatic`, the compiler of bytecode for the kernel's Lua, the suites' `lib.sh` and the site's style. luaebpf's Makefile, called from this tree's, reads this mount, and Lunatik's own build and site read the generator, `crater.class` and `crater.struct`, the build the rule too, the site the style and the suite the helpers, through the link `tests/lib.sh`. Both sides run `crater.class`: it is installed under `/lib/modules/lua/crater/`, where kernel scripts require it, always as source, since the CLI's Lua refuses the bytecode `lunatic` writes, and linked into the host's `LUA_PATH` beside `lunatik/config.lua`, where the CLI requires it as `lunatik.class`; a program file's body requires it as `crater.class`, as a kernel script does, and gets the installed copy, compiled by `lunatic`; `crater.command` and `crater.shell`, which the CLI requires, are installed under the host's `LUA_PATH` as `crater/` alone; a constant is added to `crater/generator/specs.lua`, a pull request of crater, which reaches Lunatik as one that moves the mount to a release; the mount is at the commit the mounted luaebpf records or a later one
* `luaebpf/`: the Lua to eBPF compiler (luainkernel/luaebpf), mounted as a submodule and built and installed by its own Makefile, which this tree's calls with `CRATER`, `LUNATIC_LUA` and `LUNATIC_LUAC` naming this tree's mounts, so that its own can stay empty: a package of the CLI's Lua installed under the host's `LUA_PATH` as `luaebpf/`, and `luaebpf.loader`, the C module over libbpf that loads, attaches and pins what it writes, installed under `LUA_CPATH`, with its command, `luaebpf`, under `/usr/local/bin`; its `lib/` holds the modules a program file's body requires to declare what the object carries, `bpf.xdp` among them, and one named as a kernel module is that module's compile-time twin; its guide pages, `luaebpf/doc/guide/`, are its own site's; `tests/luaebpf` holds the cases of `lunatik run --dev`, `attach`, `detach`, `stop` and `unload` alone, and the compiler's are luaebpf's, which `tests/run.sh` runs too; and a change to it is a pull request of luaebpf, which reaches Lunatik as one that moves the mount to a release

All documentation lives under `doc/`. A guide page goes in `doc/guide/` and in the `topics` of
`config.ld`, design notes go in `doc/design/<topic>/`, the C API reference is `doc/capi.md`, and LDoc
writes the site `config.ld` describes into `site/`.

What runs in the kernel, the bindings, their Lua libraries, the examples and the test scripts, lives
in `lib/`, `examples/` and `tests/`, with the tables the build writes in `autogen/`, and installs
under `/lib/modules/lua/`, the tree the kernel's `require` reads; what runs in the CLI, on the host,
lives in `bin/` and installs where the host finds it, its Lua where the host's Lua does, as
`lunatik/config.lua` is linked into the host's `LUA_PATH`; what both run lives in `crater/lib/`, and
installs on both sides, except `crater.command` and `crater.shell`, which the host alone runs.
`tools/checks/layout.sh` names a top-level directory the table does not list, a file `make install` puts
in the kernel's script tree from outside the trees that run there, one it puts in the host's Lua path
from a tree that runs only in the kernel, and a directory named as the one that holds it.

The declarations of a definition's siblings point at where it goes, as `include/stdint.h` declares the
libgcc helpers a module of the tree calls on a 32-bit kernel. That compiler's runtime lives in the core, which exports
each helper the kernel does not: klibc's in the objects `Kbuild` links into `lunatik.ko`, and the ones
the tree writes in `lunatik_libgcc.c`, never in a binding or in `lunatik_aux.c`. #2132 first took
klibc's `__umoddi3.c` into `lib/lualinux.c` and defined `__divmoddi4` in `lunatik_aux.c`, beside nothing
of their kind. `tools/checks/layout.sh` names a libgcc helper defined outside `lunatik_libgcc.c`, and a C
source of klibc included anywhere.

## Patches and commits

* A C binding of `lib/` and a move of the compiler's mount, `luaebpf/`, are two pull requests, each one
  mechanism (`harness/.agents/skills/pr-prep/conventions.md`), the binding's first and the move stacked on it, even where the compiler
  reads what the binding adds: #2235
  carried `skb:data()`'s read of a non-linear skb, in `lib/luadata.c`, `lib/luaskb.c` and `lib/luatc.c`,
  under the compiler's TC read, and the maintainer asked "why we need all these changes on luadata and
  why they are all bundled into this luaebpf PR? ... it should at very least split into many PRs".
  `tools/checks/bundled.sh` names a branch that carries both, and the Checks workflow fails it.

## Before opening a pull request

3. new API is documented and listed in `config.ld`, and `make doc-site LUA=lua5.5`,
   the CI target, exits zero: a C file that contributes to a module another file declares carries
   `@module` with the same name, which `merge = true` in `config.ld` folds, since `@submodule`
   deduces its section name from a path under `lib/`. Its exit status is read, not its output: LDoc
   quits on a module it cannot place with a line that says neither "warning" nor "error", so a grep
   for those passes a failed run; then the links are checked to land on types, not functions;

