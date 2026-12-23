--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the fsnotify order test (see order.sh).

local fsnotify = require("fsnotify")
local device   = require("device")
local fs       = require("linux.fsnotify")

local SCRATCH <const> = "/tmp/lunatik-fsnotify"
local WATCHED <const> = SCRATCH .. "/watched"
local MISSING <const> = SCRATCH .. "/missing"
local DONE    <const> = "done"

local watch = fsnotify.watch(function () end)
local stopped = watch:mark(SCRATCH, fs.OPEN)
local mark

local steps = {
	function () mark = watch:mark(WATCHED, fs.OPEN) end,
	function () mark:mask(fs.MODIFY) end,
	function () watch:mark(WATCHED, fs.OPEN) end,
	function () watch:mark(MISSING, fs.OPEN) end,
	function () mark:mask(fs.OPEN) end, -- the shell moved the file away
	function () stopped:stop() end,
}

local trigger = {name = "fsnotify_order"}
local outcome

function trigger:read(_, off)
	if off == 0 then
		local ok, err = pcall(table.remove(steps, 1))
		outcome = ok and DONE or tostring(err)
	end
	return outcome:sub(off + 1)
end

device.new(trigger)

