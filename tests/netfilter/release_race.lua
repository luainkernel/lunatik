--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Creates and stops a hook in a loop under traffic, for the netfilter release test (see release.sh).

local lunatik   = require("lunatik")
local linux     = require("linux")
local releasing = require("tests.netfilter.releasing")
local test      = require("tests.lib").test

local env = lunatik._ENV

local OBSERVE <const> = "tests/netfilter/release_observe"
local REMARK  <const> = "tests/netfilter/release_remark"
local RACE_US <const> = 2000000
local LIVE_MS <const> = 10

local function settled()
	return env[releasing.PENDING] == 0
end

local function race(create)
	local observer <close> = lunatik.runtime(OBSERVE, releasing.CONTEXT)
	local deadline = releasing.microseconds() + RACE_US
	while releasing.microseconds() < deadline do
		local runtime = create(REMARK, releasing.CONTEXT)
		linux.schedule(LIVE_MS)
		runtime:stop()
	end
	assert(env[releasing.SETS] > 0, "no callback set a mark")
	assert(env[releasing.BAD] == nil, "a ping left with the mark " .. tostring(env[releasing.BAD]))
	assert(releasing.await(settled), "a ping was dropped")
end

test("a runtime stopped under traffic leaves each packet its mark or the one its callback set", function()
	race(lunatik.runtime)
end)

test("a percpu set stopped under traffic leaves each packet its mark or the one its callback set", function()
	race(lunatik.percpu)
end)

for _, key in ipairs({releasing.PENDING, releasing.SETS, releasing.BAD}) do
	env[key] = nil
end

