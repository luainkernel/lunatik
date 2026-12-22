--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the netfilter register test (see register.sh).

local netfilter = require("netfilter")
local nf        = require("linux.nf")
local test      = require("tests.lib").test
local fields    = require("tests.netfilter.register_fields") -- register.sh writes it from the kernel's configuration
local format    = string.format

local MARK <const> = 0x10
local MASK <const> = 0x0f -- leaves MARK's bit out
local U8   <const> = 1 << 8  -- past the u8 pf
local U32  <const> = 1 << 32 -- past the unsigned int hooknum and the u32 mark and mask
local S32  <const> = 1 << 31 -- past the int priority, on either side

local notnumbers = {"x", "16", true}
local required   = {"pf", "hooknum", "priority"}

-- past each field's type, with low bits that a truncating build registers as a hook of this script's own
local pastrange = {
	pf       = {nf.proto.INET - U8, nf.proto.INET | U8},
	hooknum  = {nf.inet.LOCAL_OUT - U32, nf.inet.LOCAL_OUT | U32},
	priority = {-S32 - 1, S32},
	mark     = {MARK - U32, MARK | U32},
	mask     = {MASK - U32, MASK | U32},
}

local function accept()
	return nf.action.ACCEPT
end

local function spec(field, value)
	local opts = {
		hook     = accept,
		pf       = nf.proto.INET,
		hooknum  = nf.inet.LOCAL_OUT,
		priority = nf.ip.pri.FILTER,
	}
	opts[field] = value
	return opts
end

local function refuses(field, value, expected)
	local ok, err = pcall(netfilter.register, spec(field, value))
	assert(not ok, format("netfilter.register accepted %s = %s", field, tostring(value)))
	assert(err:match(expected), "netfilter.register raised something else: " .. err)
end

-- a family netfilter keeps no hook table for, and a hook past its family's table, which the kernel WARNs on
local notable = {
	{pf = nf.proto.UNSPEC, hooknum = nf.inet.LOCAL_OUT, field = "pf"},
	{pf = nf.proto.NETDEV, hooknum = nf.netdev.INGRESS, field = "pf"},
	{pf = nf.proto.INET,   hooknum = nf.inet.INGRESS,   field = "hooknum"},
	{pf = nf.proto.IPV4,   hooknum = nf.inet.NUMHOOKS,  field = "hooknum"},
	{pf = nf.proto.IPV6,   hooknum = nf.inet.NUMHOOKS,  field = "hooknum"},
	{pf = nf.proto.ARP,    hooknum = nf.arp.NUMHOOKS,   field = fields.ARP},
	{pf = nf.proto.BRIDGE, hooknum = nf.br.BROUTING,    field = fields.BRIDGE},
}

local function nonumber(field, value)
	refuses(field, value, format("bad field '%s' %%(number expected, got %s%%)", field, type(value)))
end

test("netfilter.register refuses a hook that is missing or not a function", function()
	refuses("hook", nil, "bad field 'hook' %(function expected, got nil%)")
	refuses("hook", "accept", "bad field 'hook' %(function expected, got string%)")
end)

test("netfilter.register refuses a mark or a mask that is not a number", function()
	for _, value in ipairs(notnumbers) do
		nonumber("mark", value)
		nonumber("mask", value)
	end
end)

test("netfilter.register refuses a required field that is missing or not a number", function()
	for _, field in ipairs(required) do
		nonumber(field, nil)
		nonumber(field, "2")
	end
end)

test("netfilter.register refuses a field past its range", function()
	for field, values in pairs(pastrange) do
		local expected = format("bad field '%s' %%(out of bounds%%)", field)
		for _, value in ipairs(values) do
			refuses(field, value, expected)
		end
	end
end)

test("netfilter.register refuses a family with no hook table and a hook past its family's table", function()
	for _, case in ipairs(notable) do
		local opts = spec("pf", case.pf)
		opts.hooknum = case.hooknum
		local ok, err = pcall(netfilter.register, opts)
		assert(not ok, format("netfilter.register accepted pf %d, hooknum %d", case.pf, case.hooknum))
		local expected = format("bad field '%s' %%(out of bounds%%)", case.field)
		assert(err:match(expected), format("pf %d, hooknum %d raised %s", case.pf, case.hooknum, err))
	end
end)

test("netfilter.register refuses a mark with a bit outside its mask", function()
	local opts = spec("mark", MARK)
	opts.mask = MASK
	local ok, err = pcall(netfilter.register, opts)
	assert(not ok, "netfilter.register accepted a mark with a bit outside its mask")
	assert(err:match("bad field 'mark' %(bits outside 'mask'%)"), "netfilter.register raised something else: " .. err)
end)

test("netfilter.register accepts a mark at the top of its range", function()
	netfilter.register(spec("mark", U32 - 1))
end)

test("netfilter.register accepts a mask at either end of its range", function()
	netfilter.register(spec("mask", 0))
	netfilter.register(spec("mask", U32 - 1))
end)

test("netfilter.register accepts a priority at either end of an int", function()
	netfilter.register(spec("priority", nf.ip.pri.FIRST))
	netfilter.register(spec("priority", nf.ip.pri.LAST))
end)

