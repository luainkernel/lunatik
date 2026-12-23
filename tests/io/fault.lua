--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the io fault test (see fault.sh).

local test   = require("tests.lib").test
local result = require("tests.io.result")

local DEVICE  <const> = "/dev/lunatik-io-fault"
local LETTERS <const> = "abcdefghijklmnopqrstuvwxyz"

local function open()
	return assert(io.open(DEVICE, "r+"))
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

local function close()
	local file = open()
	result.failed("EDQUOT", nil, file:close())
	assert(io.type(file) == "closed file", "the file stayed open")
end

test("read", read)
test("write", write)
test("close", close)

