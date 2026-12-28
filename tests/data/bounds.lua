--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the data bounds test (see run.sh).

local data = require("data")
local test = require("tests.lib").test

local PAGE    <const> = 4096
local MAXSIZE <const> = 0x7fffffff -- INT_MAX, the largest size data.new and data:resize serve
local MARK    <const> = 0x5a
local FILL    <const> = ("\xa5"):rep(16) -- longer than the widest accessor, so no last offset is 0

local accepted <const> = {1, 8, PAGE, PAGE + 1, 1 << 20}
local refused  <const> = {0, -1, MAXSIZE + 1, math.maxinteger, math.mininteger}

local widths <const> = {
	{bits = 8,  set = {"setint8", "setuint8", "setbyte"}, signed = "getint8",  unsigned = "getuint8", byte = "getbyte"},
	{bits = 16, set = {"setint16", "setuint16"},           signed = "getint16", unsigned = "getuint16"},
	{bits = 32, set = {"setint32", "setuint32"},           signed = "getint32", unsigned = "getuint32"},
}

local function refuses(what, f, ...)
	local ok, err = pcall(f, ...)
	assert(not ok, what .. " accepted a value out of its bounds")
	assert(err:match("out of bounds"), what .. " raised something else: " .. err)
end

local function takes(d, width, setter, value, signed, unsigned)
	d[setter](d, 0, value)
	local gotsigned, gotunsigned = d[width.signed](d, 0), d[width.unsigned](d, 0)
	local read = string.format("%s(%d) reads back %d and %d", setter, value, gotsigned, gotunsigned)
	assert(gotsigned == signed and gotunsigned == unsigned, read)
end

local function refusesat(buffer, offset, methods)
	for _, method in ipairs(methods) do
		refuses(string.format("%s at %d", method, offset), buffer[method], buffer, offset, MARK) -- a getter ignores MARK
	end
end

local function readsmark(buffer, offset, setter, getters)
	buffer:setstring(0, FILL)
	buffer[setter](buffer, offset, MARK)
	for _, getter in ipairs(getters) do
		local got = buffer[getter](buffer, offset)
		assert(got == MARK, string.format("%s at %d reads back %d by %s", setter, offset, got, getter))
	end
end

local function bounded(size, getters, setters)
	local buffer = data.new(#FILL)
	local last = #buffer - size
	buffer:setstring(0, FILL)
	for _, offset in ipairs({-1, last + 1}) do
		refusesat(buffer, offset, getters)
		refusesat(buffer, offset, setters)
	end
	assert(buffer:getstring(0) == FILL, "a refused offset changed the bytes")
	for _, setter in ipairs(setters) do
		readsmark(buffer, last, setter, getters)
	end
end

test("data.new accepts a size it serves", function()
	for _, size in ipairs(accepted) do
		local d = data.new(size)
		assert(#d == size, "expected " .. size .. " bytes, got " .. #d)
		d:setbyte(size - 1, MARK)
		assert(d:getbyte(size - 1) == MARK, "the last byte of " .. size .. " did not survive")
	end
end)

test("data.new refuses a size it cannot serve", function()
	for _, size in ipairs(refused) do
		refuses("data.new", data.new, size)
	end
end)

test("data.new keeps taking a mode", function()
	assert(#data.new(8, "shared") == 8, "the shared mode lost the size")
	assert(#data.new(8, "single") == 8, "the single mode lost the size")
end)

test("data:resize accepts a size it serves", function()
	local d = data.new(8)
	d:setbyte(0, MARK)

	d:resize(PAGE * 2)
	assert(#d == PAGE * 2, "growing did not take, got " .. #d)
	assert(d:getbyte(0) == MARK, "growing lost the old bytes")

	d:resize(8)
	assert(#d == 8, "shrinking did not take, got " .. #d)
	assert(d:getbyte(0) == MARK, "shrinking lost the old bytes")
end)

test("data:resize refuses a size it cannot serve", function()
	local d = data.new(8)
	local resize = getmetatable(d).resize
	d:setbyte(0, MARK)
	for _, size in ipairs(refused) do
		refuses("data:resize", resize, d, size)
	end
	assert(#d == 8, "a refused resize changed the size to " .. #d)
	assert(d:getbyte(0) == MARK, "a refused resize dropped the buffer")
end)

test("an integer setter takes its width read signed or unsigned", function()
	local d = data.new(8)
	for _, width in ipairs(widths) do
		local half = 1 << (width.bits - 1)
		for _, setter in ipairs(width.set) do
			takes(d, width, setter, -half, -half, half)
			takes(d, width, setter, -1, -1, 2 * half - 1)
			takes(d, width, setter, 2 * half - 1, -1, 2 * half - 1)
			takes(d, width, setter, half - 1, half - 1, half - 1)
		end
	end
end)

test("an integer setter refuses a value past its width and keeps the bytes", function()
	local d = data.new(8)
	for _, width in ipairs(widths) do
		local half = 1 << (width.bits - 1)
		for _, setter in ipairs(width.set) do
			d[setter](d, 0, MARK)
			refuses(setter, d[setter], d, 0, 2 * half)
			refuses(setter, d[setter], d, 0, -half - 1)
			refuses(setter, d[setter], d, 0, (1 << 32) | MARK)
			assert(d[width.unsigned](d, 0) == MARK, setter .. " changed the bytes it refused")
		end
	end
end)

test("getstring answers an empty string, and setstring writes nothing, for a zero length up to the end", function()
	local d = data.new(8)
	d:setbyte(7, MARK)
	for offset = 0, #d do
		assert(d:getstring(offset, 0) == "", "getstring(" .. offset .. ", 0) did not answer an empty string")
		d:setstring(offset, "")
	end
	assert(d:getstring(#d) == "", "getstring at the end did not answer an empty string")
	assert(d:getbyte(7) == MARK, "an empty setstring changed the bytes")
	refuses("getstring past the end", d.getstring, d, #d + 1)
	refuses("getstring with a negative length", d.getstring, d, 0, -1)
	refuses("setstring past the end", d.setstring, d, #d + 1, "")
end)

test("setint64 takes every integer", function()
	local d = data.new(8)
	for _, value in ipairs({math.mininteger, -1, math.maxinteger}) do
		d:setint64(0, value)
		local got = d:getint64(0)
		assert(got == value, "setint64(" .. value .. ") reads back " .. got)
	end
end)

test("an integer accessor takes its last offset in bounds and refuses the next one and -1", function()
	for _, width in ipairs(widths) do
		bounded(width.bits // 8, {width.signed, width.unsigned, width.byte}, width.set)
	end
	bounded(8, {"getint64"}, {"setint64"})
end)

