--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- A body of the hand-off test that reads the key as the second of two objects (see handoff.sh).

local handoff = require("tests.runtime.handoff")

local count = select("#", ...)
assert(count == 2, "a body created with two objects received " .. count .. " arguments")
handoff.check(select(2, ...))

