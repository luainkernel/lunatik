--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Recurses to the bound on nested C calls and registers a hook on the way up, from several depths, for the netfilter
-- collected test (see collected.sh).

local lunatik   = require("lunatik")
local netfilter = require("netfilter")
local hooks     = require("tests.netfilter.hooks")
local atdepths  = require("tests.lib").atdepths

local MARK <const> = 248

local function collect()
	collectgarbage() -- the finalizers of the handles of the calls that raised
	collectgarbage() -- those of their skbs
end

local cpu = lunatik.cpu()
if cpu ~= nil and cpu ~= 0 then return collect end

local live = 0

local function attempt()
	local registered = pcall(netfilter.register, hooks.localout(hooks.accept, MARK, nil, live)) -- its own priority
	if registered then
		live = live + 1
	end
	return registered
end

-- registers on the way up: each level too near the bound for the call to fit raises, until one registers
local function descend()
	local ok, registered = pcall(descend)
	return ok and registered or attempt()
end

collectgarbage("stop") -- a step in the body would release the handles on this task
atdepths(descend)
print("tests/netfilter/collected: " .. live)

return collect

