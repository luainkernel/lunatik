--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the socket sctp test (see sctp.sh).

local socket = require("socket")
local net    = require("net")
local sk     = require("linux.socket")
local lib    = require("tests.lib")

local LOCALHOST <const> = net.aton("127.0.0.1")
local ANYPORT   <const> = 0
local MESSAGE   <const> = "sctp"

local function sctp()
	return socket.new(sk.af.INET, sk.sock.SEQPACKET, sk.ipproto.SCTP)
end

lib.test("socket:send raises the EAGAIN of an SCTP socket's implicit bind that finds no free port", function()
	local holder <close> = sctp()
	holder:bind(LOCALHOST, ANYPORT)
	local _, port = holder:getsockname()
	local sender <close> = sctp()
	sender:setsockopt(sk.sol.IP, sk.ip.LOCAL_PORT_RANGE, port << 16 | port)
	lib.raises("EAGAIN", sender.send, sender, MESSAGE, LOCALHOST, port)
end)

