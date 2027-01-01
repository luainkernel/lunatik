--
-- SPDX-FileCopyrightText: (c) 2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the probe nested test, a percpu set: every runtime but the last registers the
-- targets, and the last calls probe.new on them near the limit on nested C calls (see nested.sh).

local lunatik = require("lunatik")
local cpu     = require("cpu")
local probe   = require("probe")
local systab  = require("syscall.table")
local nest    = require("tests.probe.nest")

if lunatik.cpu() ~= cpu.maxid() then
	for _, name in ipairs(nest.targets) do
		probe.new(systab[name], {pre = nest.nop})
	end
else
	nest.register()
	collectgarbage() -- while the script body still runs, releases the probe objects of the calls that raised
end

