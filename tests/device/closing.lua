--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the device closing test (see closing.sh).

local device = require("device")
local linux  = require("linux")

local BOUND <const> = 15000 -- ends the sleep where closing.sh fails before its signal

local sleeper = {name = "lunatik_closing_sleep"}

function sleeper:read()
	linux.schedule(BOUND)
	return ""
end

device.new(sleeper)
device.new{name = "lunatik_closing"}

