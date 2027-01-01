--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Runtime script for the thread order test (see order.sh): its body keeps its arguments on the stack.

local function body(...)
	coroutine.yield()
	return ...
end

return body

