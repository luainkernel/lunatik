--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Registers the quiet hook and raises, on the last runtime of a set, for the netfilter release test (see release.sh).

local lunatik   = require("lunatik")
local cpu       = require("cpu")
local releasing = require("tests.netfilter.releasing")

require("tests.netfilter.release_quiet")

local id = lunatik.cpu()
if id == nil or id == cpu.maxid() then
	releasing.enter()
	error(releasing.RAISED)
end

