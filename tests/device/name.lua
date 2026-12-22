--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the device name test (see name.sh).

local device = require("device")
local format = string.format

local refused = {[""] = "empty", ["\0x"] = "empty", ["lunatik_name_refused\0x"] = "contains zeros"}

collectgarbage("stop") -- a region a refused device took stays in /proc/devices until the runtime stops

for name, reason in pairs(refused) do
	local ok, err = pcall(device.new, {name = name})
	local expected = format("bad field 'name' %%(%s%%)", reason)
	assert(not ok and err:match(expected), format("device.new took the name %q: %s", name, err))
end

device.new({name = "lunatik%%device"})

