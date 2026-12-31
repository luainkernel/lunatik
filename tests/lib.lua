--
-- SPDX-FileCopyrightText: (c) 2025-2026 jperon <cataclop@hotmail.com>
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Helpers shared by the kernel-side test scripts, as tests/lib.sh is by the shell side.

local concat = table.concat
local traceback = debug.traceback

local DEPTHS <const> = 8

local lib = {}

local function log(what, ...)
	print(concat({what:upper(), ...}, "\t"))
end

local trace -- of the last raise a test function made

local function keeptrace(err)
	trace = traceback("", 2)
	return err
end

--- Runs a test function and prints the result, with the traceback of its raise where it fails.
-- @tparam string test_name test name.
-- @tparam function func test function to run.
-- @tparam[opt] function skip called with what `func` raised: a reason it returns reports the case skipped, not failed.
-- @usage test("Test Name", function() ... end)
function lib.test(test_name, func, skip)
	trace = nil -- a memory error raises without calling keeptrace
	local status, err = xpcall(func, keeptrace)
	local reason = not status and skip and skip(err)
	if status then
		log("pass", test_name)
	elseif reason then
		log("skip", test_name, reason)
	else
		log("fail", test_name, tostring(err), trace)
	end
end

--- Allocates a crypto object, raising "the kernel serves no <name>" where the constructor raises ENOENT, which is how
-- the crypto API answers for an algorithm no provider serves; tests/lib.sh's served_case skips a case on the message.
-- @tparam function new constructor, such as `crypto.skcipher`.
-- @tparam string name algorithm name.
-- @return the object `new` returns.
-- @usage local gcm = lib.alloc(crypto.aead, "gcm(aes)")
function lib.alloc(new, name)
	local ok, object = pcall(new, name)
	if not ok then
		error(object == "ENOENT" and "the kernel serves no " .. name or object, 0)
	end
	return object
end

--- Asserts that a call raises an error that contains the expected text.
-- @tparam string expected text the error carries, such as an errno's name.
-- @tparam function f function to call.
-- @param ... arguments to `f`.
-- @usage lib.raises("EINVAL", cipher.setkey, cipher, "")
function lib.raises(expected, f, ...)
	local ok, err = pcall(f, ...)
	assert(not ok, "no raise where " .. expected .. " was expected")
	err = tostring(err)
	assert(err:find(expected, 1, true), "raised " .. err .. " where " .. expected .. " was expected")
end

local function step(deeper, levels)
	if levels == 0 then
		deeper.call()
		return true
	end
	return deeper[levels - 1]
end

--- Calls a function from DEPTHS depths of nested C calls, each a metamethod deeper than the one before, so that what
-- it calls near the bound on them meets it at another point from each depth.
-- @tparam function call function to call, which recurses up to the bound.
-- @usage lib.atdepths(descend)
function lib.atdepths(call)
	local deeper = setmetatable({call = call}, {__index = step})
	for levels = 0, DEPTHS - 1 do
		local _ = deeper[levels]
	end
end

return lib

