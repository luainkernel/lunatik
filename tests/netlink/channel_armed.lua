--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Process-runtime script of the netlink channel test's armed cases (see channel.sh).

local lunatik = require("lunatik")
local lib     = require("tests.lib")

local RECEIVER <const> = "tests/netlink/channel_armed_recv"
local ARMED    <const> = "not allowed once the runtime is armed"

local receivers = {
	{name = "hardirq runtime", new = lunatik.runtime, context = "hardirq"},
	{name = "percpu softirq runtime", new = lunatik.percpu, context = "softirq"},
}

for _, receiver in ipairs(receivers) do
	lib.test("netlink.channel.new refuses an armed " .. receiver.name, function()
		local runtime <close> = receiver.new(RECEIVER, receiver.context)
		lib.raises(ARMED, runtime.resume, runtime)
	end)
end

