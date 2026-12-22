--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Registers two hooks, one call after the other, for the netfilter order test (see order.sh).

local netfilter = require("netfilter")
local nf        = require("linux.nf")
local hooks     = require("tests.netfilter.hooks")

local FIRST  <const> = 246
local SECOND <const> = 247

local function accept()
	return nf.action.ACCEPT
end

local first  = hooks.localout(accept, FIRST)
local second = hooks.localout(accept, SECOND)

collectgarbage("stop") -- a finalizer that ran between the calls could write the registry
netfilter.register(first)
netfilter.register(second)
collectgarbage("restart")

