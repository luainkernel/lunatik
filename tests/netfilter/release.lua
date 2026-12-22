--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Releases the quiet hook with a callback in progress, for the netfilter release test (see release.sh).

local lunatik   = require("lunatik")
local releasing = require("tests.netfilter.releasing")
local test      = require("tests.lib").test

local env = lunatik._ENV

local HOLD  <const> = "tests/netfilter/release_hold"
local QUIET <const> = "tests/netfilter/release_quiet"
local RAISE <const> = "tests/netfilter/release_raise"

local function left()
	assert(env[releasing.LEFT] >= env[releasing.SEEN], "the release returned with a callback in progress")
end

local function stops(create)
	local runtime <close> = create(QUIET, releasing.CONTEXT)
	releasing.enter()
	runtime:stop()
	left()
end

local function raises(create)
	local ok, err = pcall(create, RAISE, releasing.CONTEXT)
	assert(not ok, "the script did not raise")
	assert(err:find(releasing.RAISED, 1, true), "the script raised something else: " .. err)
	left()
end

local cases = {
	{"a runtime's stop returns once the callback in progress has", stops, lunatik.runtime},
	{"a percpu set's stop returns once the callback in progress has", stops, lunatik.percpu},
	{"a script that raises is undone once the callback in progress has returned", raises, lunatik.runtime},
	{"a percpu script that raises is undone once the callback in progress has returned", raises, lunatik.percpu},
}

local holder = lunatik.runtime(HOLD, releasing.CONTEXT)
for _, case in ipairs(cases) do
	local title, release, create = table.unpack(case)
	test(title, function() release(create) end)
end
holder:stop()

for _, key in ipairs({releasing.ENTERED, releasing.LEFT, releasing.SEEN}) do
	env[key] = nil
end

