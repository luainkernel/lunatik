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
local PIPE    <const> = MOUNT .. "/pipe"
local FILE    <const> = MOUNT .. "/file"
local SPARSE  <const> = MOUNT .. "/sparse"
local SYSCTL  <const> = "/proc/sys/kernel/cap_last_cap"
local HEAD    <const> = "head"
local LINE    <const> = "0123456789abcdef"
local LINES   <const> = 32768
local CLOSED  <const> = "attempt to use a closed file"

local content = LINE:rep(LINES) -- twice the size errno.sh gives the mount
local formats = {"a", "l", "L", "n", 0, 1}
local positions = {0, math.maxinteger} -- no byte fits past the last one
local seeks = {
	{whence = "set", offset = -1},
	{whence = "cur", offset = -#HEAD - 1},
	{whence = "cur", offset = math.maxinteger}, -- past the largest position
}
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

local function readfails(code, file)
	for _, format in ipairs(formats) do
		result.failed(code, nil, file:read(format))
	end
end

local function readdirectory()
	local file <close> = assert(io.open(DIR))
	readfails("EINVAL", file)
end

local function readwriteonly()
	for _, mode in ipairs({"w", "a"}) do
		local file <close> = assert(io.open(FILE, mode))
		readfails("EBADF", file)
		raises("EBADF", file:lines())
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

local function writefails(code, file)
	local value, message, number, written = file:write(LINE)
	result.failed(code, nil, value, message, number)
	assert(written == 0, "wrote " .. written .. " bytes")
end

local function writefull()
	local file <close> = assert(io.open(FILE, "r+"))
	file:seek("end")
	writefails("ENOSPC", file)
	assert(file:flush() == true, "the flush failed")
	assert(file:close() == true, "the close failed")
end

local function writeafterread()
	local sparse <close> = assert(io.open(SPARSE, "r+"))
	local zeros = ("\0"):rep(#HEAD)
	assert(sparse:read(#HEAD) == zeros, "the sparse file holds other bytes")
	writefails("ENOSPC", sparse)
	assert(sparse:seek() == #HEAD, "the failed write moved the file")
	assert(sparse:read(#HEAD) == zeros, "the failed write moved the read")

	local file <close> = assert(io.open(FILE, "r+"))
	local size = file:seek("end")
	file:seek("end", -#LINE)
	file:read(#HEAD)
	local value, message, number, written = file:write(content)
	result.failed("ENOSPC", nil, value, message, number)
	assert(written == #LINE - #HEAD, "wrote " .. written .. " bytes")
	assert(file:seek() == size, "the file is not where the bytes written end")
end

local function writereadonly()
	local file <close> = assert(io.open(FILE))
	for _, position in ipairs(positions) do
		assert(file:seek("set", position) == position, "the seek stopped short of " .. position)
		writefails("EBADF", file)
	end
	file:seek("set", #HEAD)
	assert(file:read("n") == 123456789, "the file holds another number")
	writefails("EBADF", file)
	assert(file:read(6) == "abcdef", "the failed write moved the read")

	local sysctl <close> = assert(io.open(SYSCTL))
	local value = sysctl:read("a")
	sysctl:seek("set")
	assert(sysctl:read(1) == value:sub(1, 1), "the sysctl holds another number")
	writefails("EBADF", sysctl)
	assert(sysctl:read("a") == value:sub(2), "the failed write dropped what was read ahead")
end

local function seeknegative()
	local file <close> = assert(io.open(FILE))
	assert(file:read(#HEAD) == HEAD, "the file holds other bytes")
	for _, seek in ipairs(seeks) do
		result.failed("EINVAL", nil, file:seek(seek.whence, seek.offset))
	end
	assert(file:read(#LINE) == LINE, "the failed seek moved the read")
end

local function seekfifo()
	local file <close> = assert(io.open(FIFO, "r+")) -- a reader alone would wait for a writer
	file:write(HEAD, LINE)
	assert(file:read(#HEAD) == HEAD, "the fifo holds other bytes")
	result.failed("ESPIPE", nil, file:seek("set"))
	result.failed("ESPIPE", nil, file:seek())
	file:write(LINE:reverse()) -- what a read that lost its buffer gets, in place of a wait for a writer
	assert(file:read(#LINE) == LINE, "the failed seek dropped what was read ahead")
end

local function writefifo()
	local file <close> = assert(io.open(PIPE, "r+"))
	file:write("123x", LINE)
	assert(file:read("n") == 123, "the fifo holds another number")
	file:write(LINE, LINE) -- more than the read below asks for, which would wait for a writer if the buffer was lost
	assert(file:read(1 + #LINE) == "x" .. LINE, "the write dropped what was read ahead")
	assert(file:read(2 * #LINE) == LINE .. LINE, "the fifo lost what was written")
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
test("read write-only", readwriteonly)
test("write part way", writepartway)
test("write full", writefull)
test("write after read", writeafterread)
test("write read-only", writereadonly)
test("seek negative", seeknegative)
test("seek fifo", seekfifo)
test("write fifo", writefifo)
test("closed file", closedfile)

