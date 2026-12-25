--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the io reopen test (see run.sh).

local test = require("tests.lib").test

local FIFO   <const> = "/tmp/lunatik_io_test.fifo"
local DEVICE <const> = "/dev/lunatik_io_test"

local function fifo()
	local first <close> = assert(io.open(FIFO, "r+"))
	assert(first:write("left"))
	assert(first:close())

	local second <close> = assert(io.open(FIFO, "r+"))
	assert(second:write("new"))
	local got = second:read(3)
	assert(got == "new", "a FIFO closed and opened again: got " .. tostring(got))
end

local function device()
	assert(io.open(DEVICE)):close()
	assert(io.open(DEVICE)):close()
end

local function reopen(context)
	test(context .. " fifo", fifo)
	test(context .. " device", device)
end

reopen("process")

return function()
	reopen("thread")
end

