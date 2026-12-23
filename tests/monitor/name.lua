--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the monitor name test (see name.sh).

local lunatik = require("lunatik")
local data    = require("data")
local fifo    = require("fifo")
local socket  = require("socket")
local sk      = require("linux.socket")
local test    = require("tests.lib").test

local unpack = table.unpack

local RAISE     <const> = "tests/monitor/name_raise"
local CAPACITY  <const> = 16
local NOTOBJECT <const> = 42

local queue  = fifo.new(CAPACITY)
local closed = fifo.new(CAPACITY)
closed:close()
local resumed <close> = lunatik.runtime(RAISE)

-- the position error() gives a message raised on the line that calls this, empty in a stripped chunk
local function here()
	return select(2, pcall(error, "", 3))
end

local function raised(expected, call, ...)
	local ok, err = pcall(call, ...)
	assert(not ok, "the call returned")
	assert(err == expected, "raised " .. tostring(err))
end

local function resume(...)
	local runtime <close> = lunatik.runtime(RAISE)
	runtime:resume(...)
end

local function relay(message)
	local buffer = data.new(#message)
	buffer:setstring(0, message)
	resume(buffer)
end

local function unconnected()
	local client <close> = socket.new(sk.af.INET, sk.sock.STREAM, 0)
	client:getpeername()
end

local cases = {
	{"a monitored method called from C raises with no name and no line",
		"bad argument #2 to '?' (out of bounds)", queue.pop, queue, CAPACITY + 1},
	{"a colon call's argument error leaves self out of the count and gives the script's line",
		here() .. "bad argument #1 to 'pop' (out of bounds)", function() queue:pop(CAPACITY + 1) end},
	{"a dot call's argument error counts self and gives the script's line",
		here() .. "bad argument #2 to 'pop' (out of bounds)", function() queue.pop(queue, CAPACITY + 1) end},
	{"a colon call on a closed object names it as a bad self",
		here() .. "calling 'pop' on bad self (closed object)", function() closed:pop(1) end},
	{"a kernel call's failure reaches a colon call as the errno's bare name", "ENOTCONN", unconnected},
	{"a resumed runtime's message reaches the caller of resume whole", "ready?\n", relay, "ready?"},
	{"a resumed runtime's argument error reaches the caller of resume whole",
		"bad argument #2 to '?' (ready)\n", relay, "bad argument #2 to '?' (ready)"},
	{"resume numbers a value it cannot carry in among the values it was given",
		here() .. "bad argument #1 to 'resume' (invalid object)", function() resumed:resume(NOTOBJECT) end},
	{"resume numbers a value it cannot carry back among the values the body gave",
		"bad argument #1 to 'resume' (invalid object)", resume},
}

for _, case in ipairs(cases) do
	test(case[1], function() raised(unpack(case, 2)) end)
end

