---
paths:
  - "**/lib/**"
  - "**/lunatik*.c"
  - "**/lunatik*.h"
  - "**/autogen/**"
  - "**/crater/generator/**"
---

# The API a script of Lunatik sees

Beside `harness/.agents/rules/api.md`, which serves a smaller API and a smaller core, the rules the
v5.0 freeze of Lunatik settled; a binding or a Lua module of `lib/` follows them whichever language it
is written in.

Lunatik's public API freezes at each major release: a minor only adds. The Lua to eBPF compiler is
outside the freeze while its guide page marks it experimental: `lunatik bpf`, `lunatik run --dev`,
`lunatik attach`, `lunatik detach`, the modules a program file's body requires and the part of Lua it
compiles may change in a minor. RTNL is answered by a softirq runtime of Lunatik, where nothing waits
on it, and not by a flag on the runtime and refusals in every binding.

* A hook a kfunc of `lib/` dispatches is `attach` and `detach` on the module.
* A Lunatik hook callback's decision is its return value. Nil, no value and a raise give the hook's
  safe default, which the registration's doc names; a value the kernel cannot take from a script is
  refused and logged, not passed on. A callback fails an operation the kernel asked for by returning a
  negative errno.
* An expected outcome of a Lunatik call is a value: nil for "there is none", with the errno's name as a
  second value when the kernel gave one, and false for "did not fit" or "did not happen". A kernel
  failure, a wrong use and an interruption by a stop raise, a kernel failure as the errno's name through
  `lunatik_throw`.
* A `linux.*` table of Lunatik holds only names a kernel header defines, keyed by the name without its
  prefix, one table per kernel family; a hook's verdict table is `action`. `linux.errno` keeps the `E`,
  the name `linux.errname` gives, and its spec in Lunatik's `crater/generator/specs.lua` says so with
  `strip = false`. A constant with no kernel name behind it, one the binding defines itself, is built at the
  binding's opener beside the C that reads it, under the module's own name, as `fsnotify.action` is.
* A top-level name belongs to a binding or to Lunatik (`lunatik`, `linux`, `examples`, `tests`), and
  the guide lists them; a script of a product lives in a directory of its own.
* A major release of Lunatik keeps no path for what it replaces: a word, a name or a shim the
  replacement made redundant goes in the release that replaces it, and a compatibility the tree keeps
  is one the maintainer asked for.

