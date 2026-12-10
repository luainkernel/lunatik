---
paths:
  - "**/lua/**"
  - "**/luac/**"
  - "**/klibc/**"
  - "**/luaebpf/**"
  - "**/include/**"
  - "**/lib/**"
  - "**/common/**"
  - "**/bin/**"
  - "**/tests/**"
  - "**/examples/**"
  - "**/autogen/**"
  - "**/doc/**"
  - "**/config.ld"
  - "**/Makefile"
  - "**/Kbuild"
  - "**/driver.lua"
  - "**/lunatik*.c"
  - "**/lunatik*.h"
---

# The tree of Lunatik

What the Layout table of AGENTS.md leaves out of its rows, and what governs where a file lives, installs
and is documented.

## Layout

The rows of the table that AGENTS.md shortens to a phrase, in full:

* `lua/`: the Lua fork (luainkernel/lua): upstream's git mirror plus the `_KERNEL` patch, which adapts Lua to the kernel and gives the VM no behaviour upstream's lacks, modifying only, `#ifndef _KERNEL` with upstream first; code the kernel side needs is added on the Lunatik side, `luac/` included, never to the fork
* `luac/`: the luac fork (luainkernel/luac): the release tarball's `luac.c`, which the git mirror does not carry, plus the `_KERNEL` patch; a bump is an "update to Lua x.y.z" commit made from the tarball
* `klibc/`: the klibc fork (luainkernel/klibc): upstream's tags mirrored, and per release a `klibc-x.y.z-kernel` branch, upstream's tag plus Lunatik's two setjmp patches (arm64 saves x18, x86_64 returns through the retpoline and rethunk thunks), which the fork's `lunatik` branch follows; the tree links only each architecture's `setjmp.S`, `archsetjmp.h` and `archconfig.h` and libgcc's 64-bit division helpers, so a bump is read against those files
* `common/`: Lua both sides run: installed under `/lib/modules/lua/`, where kernel scripts require it, as source whatever `BYTECODE` says, since the CLI's Lua refuses a chunk `lunatic` writes, and linked into the host's `LUA_PATH` under `lunatik/`, as `lunatik/config.lua` is, where the CLI requires it by that name, so that a program file's body, requiring it by the kernel's name, loads it from the kernel scripts through `lunatic`
* `luaebpf/`: the Lua to eBPF compiler (luainkernel/luaebpf), mounted as a submodule and built and installed by this tree's Makefile: a package of the CLI's Lua installed under the host's `LUA_PATH` as `luaebpf/`, and `luaebpf.loader`, the C module over libbpf that loads, attaches and pins what it writes, installed under `LUA_CPATH`; its `lib/` holds the modules a program file's body requires to declare what the object carries, `bpf.xdp` among them, and one named as a kernel module is that module's compile-time twin; the site builds its guide pages, `luaebpf/doc/guide/`, and a change to it is a pull request of luaebpf, which reaches Lunatik as one that moves the mount

All documentation lives under `doc/`. There is exactly one documentation directory: never create a
second top level one (`docs/`, `documentation/`, and the like). A guide page goes in `doc/guide/` and in
the `topics` of `config.ld`, design notes go in `doc/design/<topic>/`, the C API reference is
`doc/capi.md`, and LDoc fills the rest of `doc/`. The README is the site's home page: what it does not
say in a few lines links to a guide page.

Code lives and installs where it runs. What runs in the kernel, the bindings, their Lua libraries, the
examples and the test scripts, lives in `lib/`, `examples/` and `tests/`, with `driver.lua` and the tables
`autogen/` writes, and installs under `/lib/modules/lua/`, the tree the kernel's `require` reads; what runs
in the CLI, on the host, lives in `bin/` and installs where the host finds it, its Lua where the host's Lua
does, as `lunatik/config.lua` is linked into the host's `LUA_PATH`; what both run lives in `common/`, and
installs on both sides. A new top-level directory gets its row in the Layout table of AGENTS.md, which says which side
it is. The luaebpf compiler, which runs only in the CLI's Lua, reached review after review at the root of
the tree, installing into `/lib/modules/lua/`, and once moved to `bin/` it required `class` from `lib/`
through a copy `make install` put in its own root, from a package at `bin/luaebpf/luaebpf/`.
`tools/checks/layout.sh` names a top-level directory the table does not list, a file `make install` puts
in the kernel's script tree from outside the trees that run there, one it puts in the host's Lua path
from a tree that runs only in the kernel, and a directory named as the one that holds it.

A definition goes where the tree keeps its kind, and that place is read before the definition is
written: the declarations of its siblings point at it, as `include/stdint.h` declares the libgcc helpers
a module of the tree calls on a 32-bit kernel. That compiler's runtime lives in the core, which exports
each helper the kernel does not: klibc's in the objects `Kbuild` links into `lunatik.ko`, and the ones
the tree writes in `lunatik_libgcc.c`, never in a binding or in `lunatik_aux.c`. #2132 first took
klibc's `__umoddi3.c` into `lib/lualinux.c` and defined `__divmoddi4` in `lunatik_aux.c`, beside nothing
of their kind. `tools/checks/layout.sh` names a libgcc helper defined outside `lunatik_libgcc.c`, and a C
source of klibc included anywhere.

A module or an example that needs a second file gets a directory, not a prefixed sibling:
`examples/systrack/probe.lua` beside `device.lua`, never `systrack_device.lua` beside `systrack.lua`. The
directory is named for what it holds, never as the directory that holds it: a reader takes `x/x/` for a
copy made by mistake.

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

