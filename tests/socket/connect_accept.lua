--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Thread body for the socket connect test (see connect.sh): makes room in the backlog connect_room waits on.

local linux = require("linux")
local sk    = require("linux.socket")

local DELAY <const> = 500 -- ms, for the connect to be waiting

local function body(listener)
	linux.schedule(DELAY)
	listener:accept(sk.sock.NONBLOCK)
end

return body

