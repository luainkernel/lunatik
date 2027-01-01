--
-- SPDX-FileCopyrightText: (c) 2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Calls probe.new near the limit on nested C calls, for the probe nested test (see nested.sh).

local probe  = require("probe")
local systab = require("syscall.table")

local nest = {}

-- one target for each starting depth, so no target is registered again after its call raised
nest.targets = {"getpid", "getppid", "gettid", "getuid", "geteuid", "getgid", "getegid", "personality"}

function nest.nop() end

local handlers = {pre = nest.nop}
local rejected = {pre = 0} -- probe.new raises on it once it starts, and registers nothing

local target, outcome

-- on the way out of the recursion, the first level where probe.new starts makes the target's one call
local function attempt()
	if outcome then
		return
	end
	local _, err = pcall(probe.new, target, rejected)
	if err:find("bad field", 1, true) then
		local ok, failure = pcall(probe.new, target, handlers)
		outcome = ok and "kept" or failure
	end
end

local function descend()
	pcall(descend)
	attempt()
end

local function step(deeper, levels)
	if levels == 0 then
		descend()
		return true
	end
	return deeper[levels - 1]
end

local deeper = setmetatable({}, {__index = step})

function nest.register()
	for depth, name in ipairs(nest.targets) do
		target, outcome = systab[name], nil
		local _ = deeper[depth - 1]
		print("probe nested: " .. name .. " " .. tostring(outcome))
	end
end

return nest

