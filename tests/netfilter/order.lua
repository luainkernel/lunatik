--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Registers two hooks, one call after the other, for the netfilter order test (see order.sh).

local netfilter = require("netfilter")
local hooks     = require("tests.netfilter.hooks")

local FIRST  <const> = 246
local SECOND <const> = 247

local first  = hooks.localout(hooks.accept, FIRST)
local second = hooks.localout(hooks.accept, SECOND)

collectgarbage("stop") -- a finalizer that ran between the calls could write the registry
netfilter.register(first)
netfilter.register(second)
collectgarbage("restart")

