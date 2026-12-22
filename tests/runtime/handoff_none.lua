--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- A body of the hand-off test created with no object (see handoff.sh).

local count = select("#", ...)
assert(count == 0, "a body created with no object received " .. count .. " arguments")

