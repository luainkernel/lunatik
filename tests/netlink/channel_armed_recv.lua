--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Hardirq runtime of the netlink channel test's armed case (see channel.sh).

local channel = require("netlink.channel")

local function armed()
	channel.new("")
end

return armed

