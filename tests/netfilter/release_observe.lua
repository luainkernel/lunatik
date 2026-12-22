--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Follows each ping across the hook the netfilter release test stops under traffic (see release.sh).

local lunatik   = require("lunatik")
local net       = require("net")
local netfilter = require("netfilter")
local nf        = require("linux.nf")
local hooks     = require("tests.netfilter.hooks")
local releasing = require("tests.netfilter.releasing")

local env = lunatik._ENV

local TARGET <const> = net.aton("127.0.0.232") -- TARGET in release.sh
local ECHO   <const> = 24 -- the identifier and the sequence number of a ping, past its IPv4 header
local FILTER <const> = nf.ip.pri.FILTER

local pings = {}
local pending, sets = 0, 0

local function before(skb)
	if hooks.pinged(skb, TARGET) then
		pings[skb:data():getuint32(ECHO)] = true
		pending = pending + 1
		env[releasing.PENDING] = pending
	end
	return nf.action.ACCEPT
end

local function check(mark)
	if mark == releasing.REMARKED then
		sets = sets + 1
		env[releasing.SETS] = sets
	elseif mark ~= releasing.MARK then
		env[releasing.BAD] = mark
	end
end

local function after(skb)
	local ping = hooks.pinged(skb, TARGET) and skb:data():getuint32(ECHO)
	if ping and pings[ping] then -- one sent as this script loaded may have missed before
		pings[ping] = nil
		pending = pending - 1
		env[releasing.PENDING] = pending
		check(skb:mark())
	end
	return nf.action.ACCEPT
end

env[releasing.PENDING] = pending
env[releasing.SETS] = sets
env[releasing.BAD] = nil

-- after first: a ping that meets before alone would stay pending
netfilter.register(hooks.localout(after, nil, nil, FILTER + 1))
netfilter.register(hooks.localout(before, nil, nil, FILTER - 1))

