--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Program file of the release case (see release.sh).

local xdp     = require("bpf.xdp")
local lunatik = require("lunatik")
local action  = require("linux.xdp").action

local accept = lunatik.runtime("tests/luaebpf/accept")

-- v7.0 and later refuse the NULL that a call with no argument passes, so this call passes one
return xdp.program(function(_)
	return accept:run(action.PASS) or action.PASS
end, {name = "hold", default = action.PASS})

