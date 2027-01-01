--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the netfilter ops test (see ops.sh).

local netfilter = require("netfilter")
local nf        = require("linux.nf")
local lunatik   = require("lunatik")
local hooks     = require("tests.netfilter.hooks")

local MARK <const> = 234

local function registered()
	print("netfilter ops: registered")
	return nf.action.ACCEPT
end

local function assigned()
	return nf.action.DROP
end

local cpu = lunatik.cpu()
if cpu ~= nil and cpu ~= 0 then return end

local options = hooks.localout(registered, MARK)
netfilter.register(options):stop()
netfilter.register(options)
options.hook = assigned
collectgarbage() -- frees the skb of the stopped hook

