--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the io fault test (see fault.sh).

local test   = require("tests.lib").test
local result = require("tests.io.result")

local DEVICES <const> = "/dev/lunatik-io-"
local LETTERS <const> = "abcdefghijklmnopqrstuvwxyz"

local streams = {"positionless", "unseekable"}

local function open(name)
	return assert(io.open(DEVICES .. (name or "fault"), "r+"))
end

local function read()
	local file <close> = open()
	result.failed("EIO", nil, file:read("a", "a"))
	assert(file:read("a") == "", "a read past the failure did not reach the end")
end

local function write()
	local file <close> = open()
	assert(file:write(LETTERS) == file, "a write the device took whole failed")
	assert(file:seek() == #LETTERS, "the seek did not answer the bytes written")
	local value, message, number, written = file:write(LETTERS)
	assert(value == nil, "a write the device took nothing of succeeded")
	assert(message == "(no extra info)" and number == 0, "answered " .. message .. ", " .. number)
	assert(written == 0, "wrote " .. written .. " bytes")
end

local function seek()
	local file <close> = open("positionless")
	assert(file:read(5) == LETTERS:sub(1, 5), "the device gave other bytes")
	assert(file:read("n") == nil, "the letters read as a number") -- pushes the "f" back
	assert(file:seek() == 0, "the device keeps a position")
	assert(file:read(5) == LETTERS:sub(6, 10), "the seek dropped what was read ahead")
end

local function close()
	local file = open()
	result.failed("EDQUOT", nil, file:close())
	assert(io.type(file) == "closed file", "the file stayed open")
end

local function keepsunread(name)
	local file <close> = open(name)
	assert(file:read(5) == LETTERS:sub(1, 5), "the device gave other bytes")
	assert(file:write(LETTERS) == file, "the write failed")
	assert(file:read(5) == LETTERS:sub(6, 10), "the write dropped what was read ahead")
end

test("read", read)
test("write", write)
test("seek", seek)
test("close", close)
for _, name in ipairs(streams) do
	test(name, function()
		keepsunread(name)
	end)
end

