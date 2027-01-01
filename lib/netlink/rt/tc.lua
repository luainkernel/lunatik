--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--

---
-- Base class for the traffic control classes of rtnetlink (`qdisc`, `class`):
-- the `tcmsg` header both carry, the discipline's `kind` and its `options`,
-- and `add` and `change`, the same request for both.
-- Each class provides `disciplines`, a row for each kind whose options a
-- script gives as a table: `encode` packs that table into the payload of
-- `TCA_OPTIONS`, and `decode` reads the attributes nested in one back. The
-- options of a kind with no row are the payload itself, a string.
-- @module netlink.rt.tc
-- @see netlink.rt.object

local object  = require("netlink.rt.object")
local message = require("netlink.message")
local struct  = require("crater.struct")

local nl    = require("linux.netlink")
local rtnl  = require("linux.rtnetlink")
local sched = require("linux.tc")
local sk    = require("linux.socket")

local pack = string.pack
local str  = message.str

local tcmsg     = struct(rtnl.layout.tcmsg)
local TCMSG_LEN = tcmsg.size

local tc = object:new{}
tc.__call = object.__call

local function encode(self, kind, options)
	if type(options) ~= "table" then
		return options
	end
	local discipline = self.disciplines[kind]
	if discipline == nil then
		error(string.format("netlink.rt: the options of kind %s are a string", kind))
	end
	return discipline.encode(options)
end

function tc:header(_, ifindex)
	return tcmsg:pack(sk.af.UNSPEC, ifindex, 0, 0, 0)
end

function tc:send(mtype, opts, handle, parent, flags)
	local header = tcmsg:pack(sk.af.UNSPEC, opts.ifindex, handle, parent, 0)
	self:talk(mtype, header .. message.attrs{
		[rtnl.tca.KIND]    = opts.kind and pack("z", opts.kind) or nil,
		[rtnl.tca.OPTIONS] = encode(self, opts.kind, opts.options),
	}, flags)
end

function tc:add(opts)
	self:send(self.NEW, opts, opts.handle, opts.parent or sched.h.ROOT, nl.flag.CREATE | nl.flag.EXCL)
end

function tc:change(opts)
	self:send(self.NEW, opts, opts.handle, sched.h.UNSPEC)
end

function tc:decode(body)
	local _, ifindex, handle, parent = tcmsg:unpack(body)
	local attrs = message.parseattrs(body, TCMSG_LEN + 1)
	local kind = str(attrs[rtnl.tca.KIND])
	-- fq_pie_dump() sets NLA_F_NESTED on its options, which most disciplines leave clear
	local options = attrs[rtnl.tca.OPTIONS] or attrs[rtnl.tca.OPTIONS | nl.attr_flag.NESTED]
	local discipline = self.disciplines[kind]
	return {
		ifindex = ifindex, handle = handle, parent = parent, kind = kind,
		options = discipline and discipline.decode(message.parseattrs(options)) or options,
	}
end

return tc

