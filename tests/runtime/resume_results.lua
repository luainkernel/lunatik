--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Driver script for the resume_results test (see resume_results.sh).

local lunatik = require("lunatik")
local data    = require("data")
local check   = require("tests.runtime.check")
local test    = require("tests.lib").test
local values  = require("tests.runtime.resume_values")

local ANSWER <const>, FIRST <const>, SECOND <const>, MANY <const> = values.ANSWER, values.FIRST, values.SECOND, values.MANY
local REFUSED <const> = "bad argument #2 to 'resume' (cannot share SINGLE object)"

local rt = lunatik.runtime("tests/runtime/resume_results_recv")

-- a value that is not an object never crosses, and leaves the runtime untouched
check.raises(function() rt:resume(ANSWER) end, "invalid object")

-- a SINGLE object among the arguments, which leaves the runtime untouched too
local single = data.new(FIRST, "single")
test("resume numbers a SINGLE argument and gives the script's line", function()
	-- error() gives the position of this line, empty in a stripped chunk
	local line, ok, err = select(2, pcall(error, "", 2)), pcall(function() rt:resume(data.new(FIRST), single) end)
	assert(not ok, "resume carried a SINGLE object in")
	assert(err == line .. REFUSED, "resume raised " .. tostring(err))
end)

-- one object yielded, on a resume carrying two arguments: the value comes off the resumed stack
local one = rt:resume(data.new(FIRST), data.new(SECOND))
assert(one:getbyte(0) == ANSWER, "resume did not return the object the script yielded")

-- two objects yielded, in the order the script yielded them
local first, second = rt:resume()
assert(first:getbyte(0) == FIRST and second:getbyte(0) == SECOND, "resume reordered the yielded objects")

-- more objects than the LUA_MINSTACK slots a C function is entered with, in and back out
local sent = {}
for i = 1, MANY do
	table.insert(sent, data.new(i))
end
local back = table.pack(rt:resume(table.unpack(sent)))
assert(back.n == MANY, "resume returned " .. back.n .. " of the " .. MANY .. " objects the script yielded")
for i = 1, MANY do
	assert(#back[i] == i, "resume reordered the yielded objects at " .. i)
end

-- a yielded value that is not an object, with the runtime still suspended after it
check.raises(function() rt:resume() end, "invalid object")

-- a SINGLE object among the yielded ones, with the runtime still suspended after it
test("resume numbers a SINGLE object among the yielded ones", function()
	local ok, err = pcall(rt.resume, rt)
	assert(not ok, "resume carried a SINGLE object back")
	assert(err == REFUSED, "resume raised " .. tostring(err))
end)

-- the object the script returns
local last = rt:resume()
assert(last:getbyte(0) == ANSWER, "resume did not return the object the script returned")

-- the runtime is dead once its body has returned
check.raises(function() rt:resume() end, "cannot resume dead coroutine")

