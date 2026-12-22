--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- The hook whose callback stays with each packet it takes, for the netfilter release test (see release.sh).

local lunatik   = require("lunatik")
local netfilter = require("netfilter")
local nf        = require("linux.nf")
local hooks     = require("tests.netfilter.hooks")
local releasing = require("tests.netfilter.releasing")

local env = lunatik._ENV

local STAY_US <const> = 200000

local taken = 0

local function hold()
	taken = taken + 1
	env[releasing.ENTERED] = taken
	releasing.stay(STAY_US)
	env[releasing.LEFT] = taken
	return nf.action.ACCEPT
end

env[releasing.ENTERED] = taken
env[releasing.LEFT] = taken

netfilter.register(hooks.localout(hold, releasing.HOLD))

