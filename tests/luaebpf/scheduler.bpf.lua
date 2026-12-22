--
-- SPDX-FileCopyrightText: (c) 2026 Ashwani Kumar Kamal <ashwanikamal.im421@gmail.com>
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Program file of the scheduler case (see scheduler.sh).

local scx = require("bpf.scx")

return scx.scheduler{
	name = "luaebpfmin",
	init = function() return 0 end,
}

