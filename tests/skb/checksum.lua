--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the checksum test (see checksum.sh).

local filter    = require("tests.skb.filter")
local csum      = require("tests.skb.csum")
local byteorder = require("byteorder")
local nf        = require("linux.nf")
local ipproto   = require("linux.socket").ipproto

local PRIORITY <const> = 0x12370000
local PAYLOAD  <const> = 256
local DELTA    <const> = 16
local SHORT    <const> = 26
local IHL4     <const> = 4
local ONES     <const> = 0xffff
local MF       <const> = 0x2000
local OFFSET   <const> = 1480 // 8

local IP_TOTLEN   <const> = 2
local IP_FRAGOFF  <const> = 6
local IP_PROTOCOL <const> = 9
local IP_CHECK    <const> = 10
local IP_ADDRS    <const> = 12
local IP_ADDRSLEN <const> = 8
local IP6_ADDRS    <const> = 8
local IP6_ADDRSLEN <const> = 32
local IP6_HDRLEN   <const> = 40
local TCP_CHECK <const> = 16
local UDP_CHECK <const> = 6
local UDP_HDRLEN <const> = 8
local TCP <const> = ipproto.TCP
local UDP <const> = ipproto.UDP

local pending = {
	[PRIORITY + 1] = "fits4",
	[PRIORITY + 2] = "fits6",
	[PRIORITY + 3] = "below4",
	[PRIORITY + 4] = "past4",
	[PRIORITY + 5] = "past6",
	[PRIORITY + 6] = "ext6",
	[PRIORITY + 7] = "short4",
	[PRIORITY + 8] = "ihl4",
	[PRIORITY + 9] = "zero6",
	[PRIORITY + 10] = "raw6",
	[PRIORITY + 11] = "seed4",
	[PRIORITY + 12] = "seed6",
	[PRIORITY + 13] = "first4",
	[PRIORITY + 14] = "later4",
	[PRIORITY + 15] = "last4",
	[PRIORITY + 16] = "pend4",
}

local function iphlen(data)
	return (data:getuint8(0) & 0x0f) * 4
end

local function seeded(data, addrs, addrslen, offset, check, proto)
	return data:getuint16(offset + check) == csum.seed(data, addrs, addrslen, offset, proto)
end

local function unchanged(data, before)
	return data:getstring(0, #data) == before
end

local function headeronly(data, before)
	local hlen = iphlen(data)
	return data:checksum(0, hlen) == 0 and data:getstring(hlen, #data - hlen) == before:sub(hlen + 1)
end

local function fragment(data, fragoff, protocol)
	data:setuint16(IP_FRAGOFF, byteorder.hton16(fragoff))
	data:setuint8(IP_PROTOCOL, protocol)
	data:setuint16(IP_CHECK, 0)
	return data
end

local function shrink(skb)
	skb:resize(#skb - DELTA)
	return skb:data()
end

local prepare = {}

function prepare.fits4(skb)
	local data = skb:data()
	data:setuint16(IP_CHECK, 0)
	data:setuint16(iphlen(data) + UDP_CHECK, 0)
	return data
end

function prepare.seed4(skb)
	local data = skb:data()
	data:setuint16(IP_CHECK, 0)
	data:setuint16(iphlen(data) + TCP_CHECK, 0)
	return data
end

function prepare.fits6(skb)
	local data = skb:data()
	data:setuint16(IP6_HDRLEN + UDP_CHECK, 0)
	return data
end

-- the first payload word takes the value that makes the datagram's sum fold to 0
function prepare.zero6(skb)
	local data = prepare.fits6(skb)
	local word = IP6_HDRLEN + UDP_HDRLEN
	data:setuint16(word, 0)
	data:setuint16(word, ONES - csum.sum(data, IP6_ADDRS, IP6_ADDRSLEN, IP6_HDRLEN, UDP))
	return data
end

function prepare.below4(skb)
	local data = skb:data()
	data:setuint16(IP_TOTLEN, byteorder.hton16(iphlen(data) - 1))
	return data
end

function prepare.ext6(skb)
	return skb:data()
end

function prepare.short4(skb)
	skb:resize(SHORT)
	local data = skb:data()
	data:setuint16(IP_TOTLEN, byteorder.hton16(SHORT))
	return data
end

function prepare.ihl4(skb)
	local data = skb:data()
	data:setuint8(0, (data:getuint8(0) & 0xf0) | IHL4)
	return data
end

function prepare.first4(skb)
	return fragment(skb:data(), MF, UDP)
end

function prepare.later4(skb)
	return fragment(skb:data(), MF | OFFSET, TCP)
end

function prepare.last4(skb)
	return fragment(prepare.short4(skb), OFFSET, UDP)
end

function prepare.pend4(skb)
	return fragment(prepare.seed4(skb), MF, TCP)
end

prepare.seed6 = prepare.fits6
prepare.past4 = shrink
prepare.past6 = shrink
prepare.raw6 = prepare.fits6

local verify = {
	below4 = unchanged,
	past4  = unchanged,
	past6  = unchanged,
	ext6   = unchanged,
	short4 = unchanged,
	ihl4   = unchanged,
	first4 = headeronly,
	later4 = headeronly,
	last4  = headeronly,
	pend4  = headeronly,
}

function verify.fits4(data)
	local hlen = iphlen(data)
	return data:checksum(0, hlen) == 0 and csum.summed(data, IP_ADDRS, IP_ADDRSLEN, hlen, UDP)
end

function verify.seed4(data)
	local hlen = iphlen(data)
	return data:checksum(0, hlen) == 0 and seeded(data, IP_ADDRS, IP_ADDRSLEN, hlen, TCP_CHECK, TCP)
end

function verify.seed6(data)
	return seeded(data, IP6_ADDRS, IP6_ADDRSLEN, IP6_HDRLEN, UDP_CHECK, UDP)
end

function verify.fits6(data)
	return csum.summed(data, IP6_ADDRS, IP6_ADDRSLEN, IP6_HDRLEN, UDP)
end

verify.raw6 = verify.fits6

function verify.zero6(data)
	return data:getuint16(IP6_HDRLEN + UDP_CHECK) == ONES and verify.fits6(data)
end

local function checksum_hook(skb)
	local priority = skb:priority()
	local name = pending[priority]
	if name == nil or #skb < PAYLOAD then
		return nf.action.ACCEPT
	end
	pending[priority] = nil
	local data = prepare[name](skb)
	local before = data:getstring(0, #data)
	skb:checksum()
	print("skb checksum: " .. name .. (verify[name](data, before) and " ok" or " FAIL"))
	return nf.action.DROP
end

filter.register(checksum_hook, nf.proto.INET, nf.inet.LOCAL_OUT)

