--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Program file of the devices case (see devices.sh).

local map    = require("bpf.map")
local tc     = require("bpf.tc")
local action = require("linux.tc").action

local SHUT    <const> = 0
local DEVICES <const> = 64

local gate    = map.array("gate", {key = "I4", value = "I4", entries = 1})
local decided = map.hash("decided", {key = "I4", value = "I4", entries = DEVICES})

return tc.program(function(skb)
	local shut = gate[SHUT]
	local verdict = action.OK
	if shut and shut == 1 then
		verdict = action.SHOT
	end
	decided[skb:ifindex()] = verdict
	return verdict
end, {name = "keeper", default = action.OK})

