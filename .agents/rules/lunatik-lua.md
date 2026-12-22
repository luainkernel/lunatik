---
paths:
  - "**/*.lua"
  - "**/bin/lunatik"
---

# Lua of Lunatik

`harness/.agents/rules/lua.md` holds for `bin/lunatik` too; this file adds what Lunatik's Lua asks
beside it.

* The Lua state of a Lunatik runtime has no `math.type`; use `type(x) == "number"`.

A command of `driver.lua` calls by name a module that `commands.startup` required once and set as a
field of the global `lunatik`, never `require("foo").method()`:

    lunatik.foo = lunatik.foo or require("lunatik.foo")
    lunatik.foo.method(...)

