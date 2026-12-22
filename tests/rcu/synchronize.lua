--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--

-- Kernel-side script for the rcu.synchronize context test (see run.sh).

local lunatik = require("lunatik")
local rcu     = require("rcu")
local test    = require("tests.lib").test

local REFUSED <const> = "tests/rcu/synchronize_refused"

test("rcu.synchronize returns nothing in a process runtime", function()
	assert(select("#", rcu.synchronize()) == 0, "the wait returned a value")
end)

test("rcu.synchronize returns in the callback of rcu.foreach", function()
	local entries = rcu.table()
	local waits = 0
	entries.key = true
	rcu.foreach(entries, function()
		rcu.synchronize()
		waits = waits + 1
	end)
	assert(waits == 1, "expected 1 wait, got " .. waits)
end)

for _, context in ipairs({"softirq", "hardirq"}) do
	test("rcu.synchronize is refused in a " .. context .. " runtime", function()
		lunatik.runtime(REFUSED, context):stop() -- raises what the script's body does
	end)
end

