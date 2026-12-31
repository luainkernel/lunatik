--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- The IPv4 LOCAL_OUT hook the netfilter order, refused, collected, mark, stop, release and synchronize scripts
-- register, the callback of the order, refused and collected ones, and the test for the pings the mark and release
-- ones read (see order.sh, refused.sh, collected.sh, mark.sh, stop.sh, release.sh and synchronize.sh).

local nf        = require("linux.nf")
local byteorder = require("byteorder")

local LENGTH <const> = 84 -- an IPv4 header and the 64 bytes of ICMP of a ping
local DADDR  <const> = 16 -- the destination address in an IPv4 header

local hooks = {}

function hooks.accept()
	return nf.action.ACCEPT
end

function hooks.localout(hook, mark, mask, priority)
	return {
		hook     = hook,
		pf       = nf.proto.IPV4,
		hooknum  = nf.inet.LOCAL_OUT,
		priority = priority or nf.ip.pri.FILTER,
		mark     = mark,
		mask     = mask,
	}
end

function hooks.pinged(skb, target)
	return #skb == LENGTH and byteorder.ntoh32(skb:data():getuint32(DADDR)) == target -- length first: data() linearizes
end

return hooks

