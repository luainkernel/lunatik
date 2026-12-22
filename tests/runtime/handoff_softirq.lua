--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- The softirq script of the hand-off test (see handoff.sh).

local lunatik   = require("lunatik")
local linux     = require("linux")
local netfilter = require("netfilter")
local nf        = require("linux.nf")
local nfcount   = require("tests.runtime.nfcount")
local handoff   = require("tests.runtime.handoff")

local TRIES <const> = 500
local PAUSE <const> = 10

local env = lunatik._ENV

handoff.check(...)

env[handoff.LOOKED] = nil
print("handoff: holding")
for _ = 1, TRIES do
	if env[handoff.LOOKED] then
		break
	end
	linux.schedule(PAUSE)
end
assert(env[handoff.LOOKED], "no chunk looked while the body held")
env[handoff.LOOKED] = nil

local function hook()
	print("handoff: hook ran")
	return nf.action.ACCEPT
end

netfilter.register(nfcount.localin(hook, handoff.MARK))

