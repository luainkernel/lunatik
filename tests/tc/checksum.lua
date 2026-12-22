--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the tc checksum test (see test_tc.sh).

local tc        = require("tc")
local csum      = require("tests.skb.csum")
local byteorder = require("byteorder")
local ipproto   = require("linux.socket").ipproto

local PRIORITY   <const> = 0x17020000 -- CSUM_PRIORITY in test_tc.sh
local FRAGMENTED <const> = 0x17020001 -- FRAG_PRIORITY in test_tc.sh

local IP_FRAGOFF  <const> = 6
local IP_CHECK    <const> = 10
local IP_ADDRS    <const> = 12
local IP_ADDRSLEN <const> = 8
local IP_MF       <const> = 0x2000
local IP_OFFSET   <const> = 0x1fff
local UDP_CHECK   <const> = 6
local UDP         <const> = ipproto.UDP

local function summed(skb, net, hlen)
	net:setuint16(hlen + UDP_CHECK, 0)
	skb:checksum()
	local udp = csum.summed(net, IP_ADDRS, IP_ADDRSLEN, hlen, UDP)
	return "summed", udp, "udp " .. tostring(udp)
end

local function place(net)
	local frag = byteorder.ntoh16(net:getuint16(IP_FRAGOFF))
	return frag & IP_OFFSET == 0 and "first" or frag & IP_MF ~= 0 and "middle" or "last"
end

local function fragment(skb, net, hlen)
	local payload = net:getstring(hlen, #net - hlen)
	skb:checksum()
	local unchanged = net:getstring(hlen, #net - hlen) == payload
	return place(net), unchanged, "payload unchanged " .. tostring(unchanged)
end

local cases = {[PRIORITY] = summed, [FRAGMENTED] = fragment}

local function test_checksum(ctx)
	local skb = ctx:skb()
	local case = cases[skb:priority()] -- each datagram is the one its socket sends
	if case == nil then
		return
	end
	local net = skb:data("net")
	local hlen = (net:getuint8(0) & 0x0f) * 4
	net:setuint16(IP_CHECK, 0)
	local cell, held, detail = case(skb, net, hlen)
	local ip = net:checksum(0, hlen) == 0
	print(string.format("tc checksum: %s %s ip %s, %s", cell, ip and held and "ok" or "FAIL", ip, detail))
end

tc.attach(test_checksum)

