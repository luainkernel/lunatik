--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Thread body for the thread tests (see task.sh, name.sh and run_during_load.sh): it runs until it is stopped.
--

local thread = require("thread")
local linux  = require("linux")

return function()
	while not thread.shouldstop() do
		linux.schedule(100)
	end
end

