--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the xdp null test (see test_xdp.sh).

local xdp    = require("xdp")
local action = require("linux.xdp").action
local packet = require("tests.xdp.packet")

local function test_null(ctx)
	if packet.isping(ctx:packet()) then
		local size = #ctx:argument()
		if size == 0 then
			print("xdp null test pass: the argument is empty")
		else
			print("xdp null test fail: the argument has " .. size .. " bytes")
		end
	end
	return action.PASS
end

xdp.attach(test_null)

