--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- The hook the netfilter release test stops under traffic (see release.sh).

local netfilter = require("netfilter")
local nf        = require("linux.nf")
local hooks     = require("tests.netfilter.hooks")
local releasing = require("tests.netfilter.releasing")

local STAY_US <const> = 500
local HIGH    <const> = releasing.HIGH

local function remark()
	releasing.stay(STAY_US)
	return nf.action.ACCEPT, releasing.SET
end

netfilter.register(hooks.localout(remark, releasing.MARK & HIGH, HIGH))

