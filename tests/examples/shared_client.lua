--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side client for the examples/shared/daemon test (see shared.sh).

local linux  = require("linux")
local socket = require("socket")
local net    = require("net")
local struct = require("crater.struct")
local sk     = require("linux.socket")

local format, rep = string.format, string.rep

local HOST    <const> = "127.0.0.1"
local PORT    <const> = 90
local TIMEOUT <const> = 2
local LIMIT   <const> = 4096
local PAUSE   <const> = 100
local LINE    <const> = 1024

local timeval = struct(sk.layout.timeval)
local cases = {}
local order = {"unset", "removed", "value", "rewrite", "together", "pieces", "longest", "overlong", "keyless"}

local function connect()
	local client = socket.new(sk.af.INET, sk.sock.STREAM, sk.ipproto.TCP)
	-- an unanswered receive fails the case instead of parking its caller in D state
	client:setsockopt(sk.sol.SOCKET, sk.so.RCVTIMEO_NEW, timeval:pack(TIMEOUT, 0))
	client:connect(net.aton(HOST), PORT)
	return client
end

local function set(request)
	local client = connect()
	client:send(request .. "\n")
	client:close()
end

local function get(key)
	local client = connect()
	client:send(key .. "\n")
	local reply = client:receive(LIMIT)
	client:close()
	return reply
end

local function check(expected, ...)
	local client <close> = connect()
	for _, piece in ipairs({...}) do
		client:send(piece)
		linux.schedule(PAUSE) -- the daemon receives each piece alone
	end
	local replies = ""
	repeat
		local reply = client:receive(LIMIT)
		assert(reply, "the daemon did not end the session")
		replies = replies .. reply
	until reply == ""
	assert(replies == expected, format("expected %d bytes of replies, got %d", #expected, #replies))
end

function cases.unset()
	local reply = get("nokey")
	assert(reply == "\n", format("expected an empty line, got %d bytes", #reply))
end

function cases.removed()
	set("rm=x")
	set("rm=")
	local reply = get("rm")
	assert(reply == "\n", format("expected an empty line, got %d bytes", #reply))
end

function cases.value()
	set("foo=bar")
	local reply = get("foo")
	assert(reply == "bar\n", format("expected the value and nothing else, got %d bytes", #reply))
end

function cases.rewrite()
	set("big=barbecue")
	set("big=bar")
	local reply = get("big")
	assert(reply == "bar\n", format("expected the shorter value alone, got %d bytes", #reply))
end

function cases.together()
	check("\nbar\n\n", "tog\ntog=bar\ntog\ntog=\ntog\n\ntog\n")
end

function cases.pieces()
	check("bar\nbar\n", "pie=bar\npi", "e\npie", "\n\n")
end

function cases.longest()
	local value = rep("v", LINE - #"lon=\n")
	check(value .. "\n", "lon=" .. value .. "\nlon\n\n")
end

function cases.overlong()
	check("", rep("k", LINE))
end

function cases.keyless()
	check("bar\n", "key=bar\nkey\n=key\nkey\n")
end

for _, name in ipairs(order) do
	local ok, err = pcall(cases[name])
	print(format("shared example: %s %s", name, ok and "ok" or err))
end

