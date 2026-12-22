--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- The creator of the hand-off test that hands its key to the softirq body alone (see handoff.sh).

local handoff = require("tests.runtime.handoff")

local function body()
	handoff.create(false)
end

return body

