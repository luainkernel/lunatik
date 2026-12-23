--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Interrupt-context runtime for the cpu irq test (see run.sh).

local check = require("tests.cpu.check")

local function read()
	check.counts()
	check.maxid()
	check.bounds()
	check.stats()
end

return read

