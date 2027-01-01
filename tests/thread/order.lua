--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the thread order test (see order.sh).

local lunatik = require("lunatik")
local thread  = require("thread")
local device  = require("device")
local data    = require("data")

local DUMMY <const> = "tests/thread/dummy"
local BODY  <const> = "tests/thread/order_body"
local NAME  <const> = "lunatik_order"
local DONE  <const> = "done"
local MANY  <const> = 120

local args = {}
for _ = 1, MANY do
	table.insert(args, data.new(1))
end

local running, full, stopped = lunatik.runtime(DUMMY), lunatik.runtime(BODY), lunatik.runtime(DUMMY)
full:resume(table.unpack(args))
stopped:stop()

local steps = {
	function () thread.run(running, NAME) end,
	function () thread.run(full, NAME, table.unpack(args)) end,
	function () thread.run(stopped, NAME) end,
	function () thread.run(running, NAME) end, -- waits for the lock the first step's thread holds
}

local trigger = {name = "thread_order"}
local outcome

function trigger:read(_, off)
	if off == 0 then
		local ok, err = pcall(table.remove(steps, 1))
		outcome = ok and DONE or tostring(err)
	end
	return outcome:sub(off + 1)
end

device.new(trigger)

