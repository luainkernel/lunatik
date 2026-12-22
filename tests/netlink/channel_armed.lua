--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Process-runtime script of the netlink channel test's armed hardirq case (see channel.sh).

local lunatik = require("lunatik")
local lib     = require("tests.lib")

local RECEIVER <const> = "tests/netlink/channel_armed_recv"
local ARMED    <const> = "not allowed once the runtime is armed"

lib.test("netlink.channel.new refuses an armed hardirq runtime", function()
	local runtime <close> = lunatik.runtime(RECEIVER, "hardirq")
	lib.raises(ARMED, runtime.resume, runtime)
end)

