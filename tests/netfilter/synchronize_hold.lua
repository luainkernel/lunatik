--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- The hook whose callback counts the packets it read the flag set for, as it takes one and as it ends, for the
-- netfilter synchronize test (see synchronize.sh).

local lunatik   = require("lunatik")
local netfilter = require("netfilter")
local nf        = require("linux.nf")
local hooks     = require("tests.netfilter.hooks")
local releasing = require("tests.netfilter.releasing")

local env = lunatik._ENV

local MARK    <const> = 233
local STAY_US <const> = 10000
local READ    <const> = releasing.READ .. lunatik.cpu()
local FLAGGED <const> = releasing.FLAGGED .. lunatik.cpu()

local flagged = 0

local function hold()
	local flag = env[releasing.FLAG]
	if flag then
		env[READ] = flagged + 1
	end
	releasing.stay(STAY_US)
	if flag then
		flagged = flagged + 1
		env[FLAGGED] = flagged
	end
	return nf.action.ACCEPT
end

env[READ] = flagged
env[FLAGGED] = flagged

netfilter.register(hooks.localout(hold, MARK)) -- the pings synchronize.sh marks

