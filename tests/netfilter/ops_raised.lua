--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Registers hooks at the bound on nested C calls in a runtime of a percpu set, for the netfilter ops test (see ops.sh).

local netfilter = require("netfilter")
local lunatik   = require("lunatik")
local hooks     = require("tests.netfilter.hooks")

local MARK  <const> = 235
local HOOKS <const> = 8

if lunatik.cpu() ~= 0 then return end

local priority = 0

-- registers on the way up: each level too near the bound for the call to fit raises, until one registers
local function descend()
	local ok, registered = pcall(descend)
	return ok and registered or pcall(netfilter.register, hooks.localout(hooks.accept, MARK, nil, priority))
end

collectgarbage("stop") -- a finalizer run near the bound would raise too, and free nothing
local calls = {descend}
for _ = 1, HOOKS do
	pcall(table.unpack(calls))
	priority = priority + 1
	table.insert(calls, 1, pcall) -- the next descent starts a C call deeper, and meets the bound at another point
end
collectgarbage() -- frees the skbs of the calls that raised

