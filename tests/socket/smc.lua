--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the socket smc test (see smc.sh).

local socket = require("socket")
local net    = require("net")
local struct = require("struct")
local sk     = require("linux.socket")
local test   = require("tests.lib").test

local LOCALHOST  <const> = net.aton("127.0.0.1")
local ANYPORT    <const> = 0
local TIMEOUT_US <const> = 100000
local FLOOD      <const> = string.rep("x", 1 << 20)
local ATTEMPTS   <const> = 1024

local timeval = struct(sk.layout.timeval)

local function fill(sock)
	for _ = 1, ATTEMPTS do
		local sent = sock:send(FLOOD)
		if not sent then
			return sent
		end
	end
	error("a send to a full buffer never ended with nothing queued")
end

test("socket:send on an IPPROTO_SMC socket answers false when a send timeout ends the wait", function()
	local listener <close> = socket.new(sk.af.INET, sk.sock.STREAM, sk.ipproto.TCP)
	listener:bind(LOCALHOST, ANYPORT)
	listener:listen()
	local client <close> = socket.new(sk.af.INET, sk.sock.STREAM, sk.ipproto.SMC)
	client:setsockopt(sk.sol.SOCKET, sk.so.SNDTIMEO_NEW, timeval:pack(0, TIMEOUT_US))
	client:connect(listener:getsockname())
	local session <close> = listener:accept()
	assert(fill(client) == false, "a send its timeout ended did not answer false")
end)

