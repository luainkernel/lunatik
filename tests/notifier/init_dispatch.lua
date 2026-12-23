--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the notifier init_dispatch test (see init_dispatch.sh).

local notifier = require("notifier")
local seen = 0

local function cb()
	seen = seen + 1
	return 0
end

local n = notifier.netdevice(cb)
assert(seen >= 1, "expected at least one replayed NETDEV event during init (got " .. seen .. ")")
n:stop()

