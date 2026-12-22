--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the lockdown test (see run.sh).
--

local device  = require("device")
local linux   = require("linux")
local lunatik = require("lunatik")
local thread  = require("thread")

require("tests.lockdown.ran")

local CHILD <const> = "tests/lockdown/child"

print("lockdown: locked down: " .. tostring(lunatik.lockeddown()))
device.new({name = "lunatik_lockdown"})

return function()
	local child  = lunatik.runtime(CHILD)
	local worker = thread.run(child, "lockdown")
	while not thread.shouldstop() do
		linux.schedule(100)
	end
	worker:stop()
	child:stop()
end

