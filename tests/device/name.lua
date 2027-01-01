--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the device name test (see name.sh).

local device = require("device")
local format = string.format
local rep    = string.rep

local NAME_MAX <const> = 255 -- the longest name of a file, from linux/limits.h

local empty = "bad field 'name' (empty)"
local refused = {
	[""] = empty,
	["\0x"] = empty,
	["lunatik_name_refused\0x"] = "bad field 'name' (contains zeros)",
	[rep("y", NAME_MAX + 1)] = "'name' is too long",
}

collectgarbage("stop") -- a region a refused device took stays in /proc/devices until the runtime stops

for name, message in pairs(refused) do
	local ok, err = pcall(device.new, {name = name})
	assert(not ok and err:find(message, 1, true), format("device.new took the name %q: %s", name, err))
end

device.new({name = rep("x", NAME_MAX)})
device.new({name = "lunatik%%device"})

