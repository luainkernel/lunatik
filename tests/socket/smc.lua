--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the socket smc test (see smc.sh).

local socket = require("socket")
local sk     = require("linux.socket")
local lib    = require("tests.lib")

local REFUSAL <const> = "SMC needs a socket with a file"

lib.test("socket.new refuses the SMC family", function()
	lib.raises(REFUSAL, socket.new, sk.af.SMC, sk.sock.STREAM, 0)
end)

if sk.ipproto.SMC then -- v6.11 and later
	lib.test("socket.new refuses the SMC protocol on AF_INET and AF_INET6", function()
		lib.raises(REFUSAL, socket.new, sk.af.INET, sk.sock.STREAM, sk.ipproto.SMC)
		lib.raises(REFUSAL, socket.new, sk.af.INET6, sk.sock.STREAM, sk.ipproto.SMC)
	end)
end

