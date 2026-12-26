--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Asserts what a failed io call answered, for the errno, fault and owner tests (see run.sh).

local errno = require("linux.errno")

local result = {}

-- value and what follows it are the call's own results
function result.failed(code, path, value, message, number)
	local expected = path and path .. ": " .. code or code
	assert(value == nil, "no failure where " .. code .. " was expected")
	assert(message == expected, "the message is " .. tostring(message) .. " where " .. expected .. " was expected")
	assert(number == errno[code], "the errno is " .. tostring(number) .. " where " .. code .. " was expected")
end

return result

