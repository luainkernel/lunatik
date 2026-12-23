--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- A body that raises the message it is handed, or returns a number where it is handed none, for the name
-- test (see name.sh).

local NOTOBJECT <const> = 42

local function raise(message)
	if message == nil then
		return NOTOBJECT
	end
	error(message:getstring(0), 0)
end

return raise

