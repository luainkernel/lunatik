--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the thread name test (see name.sh).
--

local lunatik = require("lunatik")
local linux   = require("linux")
local thread  = require("thread")

local BODY <const> = "tests/thread/dummy"
local NAME <const> = "%s%p thread"

return function()
	for _, name in ipairs{NAME, NAME .. "\0x"} do
		local worker = thread.run(lunatik.runtime(BODY), name)
		local comm = worker:task():comm()

		worker:stop()
		assert(comm == NAME, "thread.run named the thread " .. comm)
	end
	print("thread name: ok")
	while not thread.shouldstop() do
		linux.schedule(100)
	end
end

