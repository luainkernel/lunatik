--
-- SPDX-FileCopyrightText: (c) 2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the device duplicate test (see duplicate.sh).

local device = require("device")

local NAME <const> = "lunatik_duplicate"

local function refuse()
	local driver = {name = NAME}
	local ok, err = pcall(device.new, driver)
	assert(not ok and err:match("EEXIST"), "device.new took a name another device holds: " .. tostring(err))
	return driver
end

device.new{name = NAME}
local dropped = setmetatable({refuse()}, {__mode = "v"})
collectgarbage()
assert(dropped[1] == nil, "a refused device.new kept its driver")

