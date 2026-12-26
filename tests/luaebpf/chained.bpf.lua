--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Program file of two TC programs whose names sort against their order (see place.sh and devices.sh).

local tc     = require("bpf.tc")
local action = require("linux.tc").action

local function pass(_)
	return action.UNSPEC
end

tc.program(pass, {name = "outer", default = action.UNSPEC})
return tc.program(pass, {name = "inner", default = action.UNSPEC})

