--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the cpu irq test (see run.sh).

local lunatik = require("lunatik")
local test    = require("tests.lib").test

local RECEIVER <const> = "tests/cpu/irq_recv"

local contexts <const> = {"softirq", "hardirq"}

for _, context in ipairs(contexts) do
	test("the iterators, the counts, maxid and stats answer in an armed " .. context .. " runtime", function()
		local runtime <close> = lunatik.runtime(RECEIVER, context)
		runtime:resume()
	end)
end

