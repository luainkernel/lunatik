--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the lockdown test (see run.sh): the body of the thread starts.lua runs.
--

local linux  = require("linux")
local thread = require("thread")

return function()
	print("lockdown: child ran")
	while not thread.shouldstop() do
		linux.schedule(100)
	end
end

