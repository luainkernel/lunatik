--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- The creator of the hand-off test's control, which also publishes its key in lunatik._ENV (see handoff.sh).

local handoff = require("tests.runtime.handoff")

local function body()
	handoff.create(true)
end

return body

