--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Assertions shared by the linux scripts (see run.sh).

local lunatik = require("lunatik")

local check = {}

function check.carries(name, constants, values)
	for key, value in pairs(values) do
		local got = constants[key]
		assert(got == value, string.format("linux.%s.%s: %s", name, key, tostring(got)))
	end
end

function check.holds(name, constants, names)
	local expected = {}
	for _, key in ipairs(names) do
		assert(constants[key] ~= nil, string.format("linux.%s.%s is missing", name, key))
		expected[key] = true
	end
	for key in pairs(constants) do
		assert(expected[key], string.format("linux.%s.%s is outside its family", name, key))
	end
end

-- a runtime is armed past its body, which is the state a hook calls from; resume reaches it
function check.armed(receiver, context)
	local runtime <close> = lunatik.runtime(receiver, context)
	runtime:resume()
end

return check

