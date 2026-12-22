--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Clears the flag the callbacks read and counts them, for the netfilter synchronize test (see synchronize.sh).

local lunatik   = require("lunatik")
local linux     = require("linux")
local cpu       = require("cpu")
local rcu       = require("rcu")
local releasing = require("tests.netfilter.releasing")
local test      = require("tests.lib").test

local env = lunatik._ENV

local HOLD    <const> = "tests/netfilter/synchronize_hold"
local ROUNDS  <const> = 20
local LEFT_MS <const> = 50

local function counts()
	local flagged = {}
	for id in cpu.online() do
		flagged[id] = env[releasing.FLAGGED .. id]
	end
	return flagged
end

local function total()
	local sum = 0
	for _, count in pairs(counts()) do
		sum = sum + count
	end
	return sum
end

local function everywhere(before)
	for id, count in pairs(counts()) do
		if count == before[id] then
			return false
		end
	end
	return true
end

-- whether a callback that read the flag set has yet to end
local function reading()
	for id in cpu.online() do
		if env[releasing.READ .. id] ~= env[releasing.FLAGGED .. id] then
			return true
		end
	end
	return false
end

-- how many callbacks that read the flag set ended after the counts were read
local function round(wait)
	local before = counts()
	env[releasing.FLAG] = true
	assert(releasing.await(everywhere, before), "a CPU's callback read no flag set")
	assert(releasing.await(reading), "no callback that read the flag set is in progress")
	env[releasing.FLAG] = false
	wait()
	local count = total()
	linux.schedule(LEFT_MS) -- past any callback in progress, which stays 10 ms
	return total() - count
end

local function late(wait)
	local holder <close> = lunatik.percpu(HOLD, releasing.CONTEXT)
	local ended = 0
	for _ = 1, ROUNDS do
		ended = ended + round(wait)
	end
	return ended
end

test("no callback that read the flag set is in progress after rcu.synchronize", function()
	local ended = late(rcu.synchronize)
	assert(ended == 0, ended .. " callbacks ended after the wait")
end)

test("without the wait a callback that read the flag set is in progress", function()
	assert(late(function() end) > 0, "no callback was in progress as the flag was cleared")
end)

env[releasing.FLAG] = nil
for id in cpu.possible() do
	env[releasing.READ .. id] = nil
	env[releasing.FLAGGED .. id] = nil
end

