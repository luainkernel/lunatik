--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the device waiting test (see waiting.sh).

local device = require("device")
local linux  = require("linux")

local BOUND <const> = 15000 -- ends the sleep where waiting.sh fails before its signal

local waiting = device.new{name = "lunatik_waiting"}
local stopper = {name = "lunatik_waiting_stop"}

function stopper:read()
	linux.schedule(BOUND)
	waiting:stop()
	return ""
end

device.new(stopper)

