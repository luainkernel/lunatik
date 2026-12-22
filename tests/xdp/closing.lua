--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the xdp closing case (see test_xdp.sh).

local linux  = require("linux")
local xdp    = require("xdp")
local action = require("linux.xdp").action
local packet = require("tests.xdp.packet")

local HOLD <const> = 5000 -- longer than a ping of test_xdp.sh waits for its answer

local function pass(ctx)
	if packet.isping(ctx:packet()) then
		print("xdp closing: answered")
	end
	return action.PASS
end

local function hold()
	print("xdp closing: held")
	linux.schedule(HOLD)
end

xdp.attach(pass)
sentinel = setmetatable({}, {__gc = hold})

