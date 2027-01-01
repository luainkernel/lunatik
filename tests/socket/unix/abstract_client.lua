--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Client side of the socket.unix abstract address test (see abstract.sh).

local unix = require("socket.unix")
local struct = require("crater.struct")
local sk = require("linux.socket")

local PEER    <const> = "\0lunatikpeer"
local DGRAM   <const> = "\0lunatikpeerdgram"
local BUFSIZE <const> = 64
local TIMEOUT <const> = 2

local timeval = struct(sk.layout.timeval)

local client = unix.stream(PEER)
-- a peer that never answers fails the case instead of parking the client in its receive
client.socket:setsockopt(sk.sol.SOCKET, sk.so.RCVTIMEO_NEW, timeval:pack(TIMEOUT, 0))

client:connect()
client:send("ping")

local reply = client:receive(BUFSIZE)
assert(reply == "pong", "expected 'pong', got: " .. tostring(reply))

client:close()

local sender = unix.dgram()
sender:sendto("ping", DGRAM)
sender:close()

print("unix abstract: client ok")

