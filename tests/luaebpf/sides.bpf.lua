--
-- SPDX-FileCopyrightText: (c) 2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Program file of a TC program at each hook, ingress first (see place.sh).

local tc     = require("bpf.tc")
local action = require("linux.tc").action

local function pass(_)
	return action.UNSPEC
end

tc.program(pass, {name = "inward", default = action.UNSPEC})
return tc.program(pass, {name = "outward", egress = true, default = action.UNSPEC})

