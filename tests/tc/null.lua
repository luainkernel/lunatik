--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the tc null test (see test_tc.sh).

local tc     = require("tc")
local action = require("linux.tc").action
local packet = require("tests.tc.packet")

local function test_null(ctx)
	if packet.isping(ctx:skb():data()) then
		local size = #ctx:argument()
		if size == 0 then
			print("tc null test pass: the argument is empty")
		else
			print("tc null test fail: the argument has " .. size .. " bytes")
		end
	end
	return action.OK
end

tc.attach(test_null)

