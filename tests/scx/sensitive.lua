--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the scx runqueue test, its sensitive case (see run.sh).

local lunatik = require("lunatik")
local scx     = require("scx")

local SIZE    <const> = 1024
local LEFT    <const> = 0xdd
local CLEARED <const> = 0xee

local function free(byte)
	string.rep(string.char(byte), SIZE)
	collectgarbage()
end

local function leave()
	free(LEFT)
end

local function clear()
	lunatik.sensitive()
	free(CLEARED)
end

local steps = {leave, clear}
local step = 0

local function enqueue()
	step = step + 1
	if step <= #steps then
		steps[step]()
	end
end

scx.attach(enqueue)

