--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the io errno test (see errno.sh).

local lib    = require("tests.lib")
local result = require("tests.io.result")

local test, raises = lib.test, lib.raises

local MOUNT   <const> = "/tmp/lunatik-io-errno/mnt"
local MISSING <const> = MOUNT .. "/missing"
local DIR     <const> = MOUNT .. "/dir"
local NODE    <const> = MOUNT .. "/node"
local FIFO    <const> = MOUNT .. "/fifo"
local FILE    <const> = MOUNT .. "/file"
local HEAD    <const> = "head"
local LINE    <const> = "0123456789abcdef"
local LINES   <const> = 32768
local CLOSED  <const> = "attempt to use a closed file"

local content = LINE:rep(LINES) -- twice the size errno.sh gives the mount
local formats = {"a", "l", "L", "n", 0, 1}
local methods = {"read", "write", "lines", "flush", "seek", "close"}

local function openmissing()
	result.failed("ENOENT", MISSING, io.open(MISSING))
end

local function opendenied()
	result.failed("EACCES", NODE, io.open(NODE))
end

local function opendirectory()
	result.failed("EISDIR", DIR, io.open(DIR, "w"))
end

local function linesmissing()
	raises("cannot open file '" .. MISSING .. "' (ENOENT)", io.lines, MISSING)
end

local function linesdirectory()
	local iterator, _, _, opened <close> = io.lines(DIR)
	raises("EINVAL", iterator)
	local file <close> = assert(io.open(DIR))
	raises("EINVAL", file:lines())
end

local function readdirectory()
	local file <close> = assert(io.open(DIR))
	for _, format in ipairs(formats) do
		result.failed("EINVAL", nil, file:read(format))
	end
end

local function writepartway()
	local file <close> = assert(io.open(FILE, "w+"))
	local value, message, number, written = file:write(HEAD, content)
	result.failed("ENOSPC", nil, value, message, number)
	assert(written > #HEAD and written < #HEAD + #content, "wrote " .. written .. " bytes")
	assert(file:seek("end") == written, "the file does not hold the " .. written .. " bytes written")
	file:seek("set")
	assert(file:read("a") == (HEAD .. content):sub(1, written), "the file holds other bytes")
end

local function writefull()
	local file <close> = assert(io.open(FILE, "r+"))
	file:seek("end")
	local value, message, number, written = file:write(LINE)
	result.failed("ENOSPC", nil, value, message, number)
	assert(written == 0, "wrote " .. written .. " bytes to a full device")
	assert(file:flush() == true, "the flush failed")
	assert(file:close() == true, "the close failed")
end

local function seeknegative()
	local file <close> = assert(io.open(FILE))
	result.failed("EINVAL", nil, file:seek("set", -1))
end

local function seekfifo()
	local file <close> = assert(io.open(FIFO, "r+")) -- a reader alone would wait for a writer
	result.failed("ESPIPE", nil, file:seek("set"))
end

local function closedfile()
	local file = assert(io.open(DIR))
	assert(file:close() == true, "the close failed")
	for _, method in ipairs(methods) do
		raises(CLOSED, file[method], file)
	end
end

test("open missing", openmissing)
test("open denied", opendenied)
test("open directory", opendirectory)
test("lines missing", linesmissing)
test("lines directory", linesdirectory)
test("read directory", readdirectory)
test("write part way", writepartway)
test("write full", writefull)
test("seek negative", seeknegative)
test("seek fifo", seekfifo)
test("closed file", closedfile)

