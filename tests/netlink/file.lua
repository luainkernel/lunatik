--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the netlink file test (see file.sh).

local socket = require("socket")
local sk     = require("linux.socket")
local nl     = require("linux.netlink")
local test   = require("tests.lib").test

local PORT    <const> = 0x4c554e41 -- past PID_MAX_LIMIT: neither a process nor the kernel picks it
local SOCKETS <const> = 1024       -- as file.sh counts

collectgarbage("stop") -- the sockets stay open until the runtime stops

local function route()
	return socket.new(sk.af.NETLINK, sk.sock.RAW, nl.proto.ROUTE)
end

test("a closed netlink socket frees its port id at once", function()
	for _ = 1, 2 do
		local sock <close> = route()
		sock:bind(PORT)
	end
end)

for _ = 1, SOCKETS do
	route()
end

