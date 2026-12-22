--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the socket smc test (see smc.sh).

local socket    = require("socket")
local byteorder = require("byteorder")
local sk        = require("linux.socket")
local lib       = require("tests.lib")
local attempt   = require("tests.socket.attempt")

local REFUSAL   <const> = "SMC needs a socket with a file"
local PROTO_SMC <const> = 256 -- IPPROTO_SMC, which sk.ipproto names on v6.11 and later

local function spared(...)
	local ok, err = attempt.new(socket.new, ...)
	assert(ok or not tostring(err):find(REFUSAL, 1, true), "refused as an SMC socket")
end

lib.test("socket.new refuses the SMC family", function()
	lib.raises(REFUSAL, socket.new, sk.af.SMC, sk.sock.STREAM, 0)
end)

if sk.ipproto.SMC then -- v6.11 and later
	lib.test("socket.new refuses the SMC protocol on AF_INET and AF_INET6", function()
		lib.raises(REFUSAL, socket.new, sk.af.INET, sk.sock.STREAM, sk.ipproto.SMC)
		lib.raises(REFUSAL, socket.new, sk.af.INET6, sk.sock.STREAM, sk.ipproto.SMC)
	end)
end

lib.test("socket.new leaves a protocol 256 that names no SMC socket to the kernel", function()
	spared(sk.af.PACKET, sk.sock.RAW, byteorder.hton16(PROTO_SMC))
	spared(sk.af.INET, sk.sock.RAW, PROTO_SMC)
	spared(sk.af.INET6, sk.sock.RAW, PROTO_SMC)
end)

