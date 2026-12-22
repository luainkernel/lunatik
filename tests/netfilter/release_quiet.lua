--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- A hook no packet reaches, for the netfilter release test (see release.sh).

local netfilter = require("netfilter")
local nf        = require("linux.nf")

local MARK <const> = 0x2870

local function accept()
	return nf.action.ACCEPT
end

netfilter.register{
	hook     = accept,
	pf       = nf.proto.ARP,
	hooknum  = nf.arp.FORWARD, -- br_netfilter alone calls it, for a frame a bridge forwards
	priority = nf.ip.pri.FILTER,
	mark     = MARK,
}

