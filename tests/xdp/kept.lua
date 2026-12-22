--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the xdp kept test (see test_xdp.sh).

local xdp       = require("xdp")
local netfilter = require("netfilter")
local nf        = require("linux.nf")
local action    = require("linux.xdp").action
local lib       = require("tests.lib")
local packet    = require("tests.xdp.packet")

local UNSET <const> = "ctx is not set"

-- packet and argument first: without the check, ingress and queue would dereference NULL
local accessors = {"packet", "argument", "ingress", "queue"}

local kept

local function keep(ctx)
	if packet.isping(ctx:packet()) then
		kept = ctx
	end
	return action.PASS
end

local function readkept()
	if not kept then
		return
	end
	local ctx = kept
	kept = nil
	for _, name in ipairs(accessors) do
		local ok, err = pcall(lib.raises, UNSET, ctx[name], ctx)
		if not ok then
			print("xdp kept test fail: " .. name .. ": " .. err)
			return
		end
	end
	print("xdp kept test pass: every accessor raised past the callback")
end

netfilter.register{
	hook     = readkept,
	pf       = nf.proto.IPV4,
	hooknum  = nf.inet.LOCAL_IN,
	priority = nf.ip.pri.FILTER,
}
xdp.attach(keep)

