--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- What the scripts of the hand-off test share (see handoff.sh).

local lunatik = require("lunatik")
local data    = require("data")
local rcu     = require("rcu")

local insert = table.insert

local env = lunatik._ENV

local handoff = {
	SECRET    = "lunatik 2774 key",
	SOFTIRQ   = "tests/runtime/handoff_softirq",
	LOOKED    = "handoff_looked",
	PUBLISHED = "handoff_published",
	MARK      = 211,
}

function handoff.key()
	local key = data.new(#handoff.SECRET)
	key:setstring(0, handoff.SECRET)
	return key
end

function handoff.check(...)
	local count = select("#", ...)
	assert(count == 1, "the body received " .. count .. " arguments")
	local key = ...
	assert(key:getstring(0, #handoff.SECRET) == handoff.SECRET, "the body read another key")
end

-- a spawned creator: the softirq runtime it creates is the runner's, so lunatik stop ends it
function handoff.create(publish)
	local key = handoff.key()
	env[handoff.PUBLISHED] = publish and key or nil
	local ok, runtime = pcall(lunatik.runtime, handoff.SOFTIRQ, "softirq", key)
	env[handoff.PUBLISHED] = nil
	assert(ok, runtime)
	env.runtimes[handoff.SOFTIRQ] = runtime
end

local function holds(object)
	local ok, bytes = pcall(object.getstring, object, 0, #handoff.SECRET)
	return ok and bytes == handoff.SECRET
end

local find

local function reaches(value)
	if type(value) ~= "userdata" then
		return false
	end
	local nested, inside = pcall(find, value) -- rcu.foreach raises on what is not an rcu.table
	return (nested and inside) or holds(value)
end

function find(entries)
	local values = {}
	rcu.foreach(entries, function (_, value) insert(values, value) end)
	for _, value in ipairs(values) do
		if reaches(value) then
			return true
		end
	end
	return false
end

-- the chunk the driver runs while the softirq body waits: whether lunatik._ENV holds the key
function handoff.probe()
	local found = find(env)
	env[handoff.LOOKED] = true
	return found
end

return handoff

