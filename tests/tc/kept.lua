--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the tc kept test (see test_tc.sh).

local tc        = require("tc")
local netfilter = require("netfilter")
local nf        = require("linux.nf")
local action    = require("linux.tc").action
local lib       = require("tests.lib")
local packet    = require("tests.tc.packet")

local UNSET <const> = "ctx is not set"

local methods = {"skb", "argument"}

local kept

local function keep(ctx)
	if packet.isecho(ctx:skb():data()) then
		kept = ctx
	end
	return action.OK
end

local function readkept()
	if not kept then
		return
	end
	local ctx = kept
	kept = nil
	for _, name in ipairs(methods) do
		local ok, err = pcall(lib.raises, UNSET, ctx[name], ctx)
		if not ok then
			print("tc kept test fail: " .. name .. ": " .. err)
			return
		end
	end
	print("tc kept test pass: both methods raised past the callback")
end

netfilter.register{
	hook     = readkept,
	pf       = nf.proto.IPV4,
	hooknum  = nf.inet.LOCAL_IN,
	priority = nf.ip.pri.FILTER,
}
tc.attach(keep)

