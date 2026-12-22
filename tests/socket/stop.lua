--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the socket stop test (see stop.sh).

local inet   = require("socket.inet")
local unix   = require("socket.unix")
local struct = require("struct")
local sk     = require("linux.socket")
local wait   = require("tests.socket.stop_wait")

local format = string.format

local NAME     <const> = "\0lunatikstop"
local ANYPORT  <const> = 0
-- a backlog the first connect fills
local FULL     <const> = 0
local TIMEOUT  <const> = 10 -- seconds, past the stop stop.sh sends
local FILL_US  <const> = 100000 -- what each send that fills the buffers waits
local SIZE     <const> = 64
local BUFSIZE  <const> = 4096
local MESSAGE  <const> = "stop"
-- more than the send and receive buffers of BUFSIZE take while nobody reads
local FLOOD    <const> = string.rep("x", 1 << 20)
local RCVTIMEO <const> = sk.so.RCVTIMEO_NEW
local SNDTIMEO <const> = sk.so.SNDTIMEO_NEW

local timeval = struct(sk.layout.timeval)

local function setoption(sock, option, value)
	sock.socket:setsockopt(sk.sol.SOCKET, option, value)
end

local function bounded()
	local sock = unix.stream(NAME)
	setoption(sock, RCVTIMEO, timeval:pack(TIMEOUT, 0))
	setoption(sock, SNDTIMEO, timeval:pack(TIMEOUT, 0))
	return sock
end

local waits = {}

function waits.receive(_, client)
	return client:receive(SIZE)
end

function waits.accept(listener)
	listener:accept() -- takes the client's connection, the one pending
	return listener:accept()
end

function waits.send(_, client)
	setoption(client, sk.so.SNDBUF, BUFSIZE)
	setoption(client, SNDTIMEO, timeval:pack(0, FILL_US))
	local sent = client:send(FLOOD)
	assert(sent < #FLOOD, "the buffers took the whole message")
	while client:send(MESSAGE) do end -- an acknowledgement over TCP still frees room for a few
	setoption(client, SNDTIMEO, timeval:pack(TIMEOUT, 0))
	return client:send(MESSAGE)
end

waits["send over TCP"] = function()
	local listener <close> = inet.tcp()
	setoption(listener, sk.so.RCVBUF, BUFSIZE)
	listener:bind(inet.localhost, ANYPORT)
	listener:listen()
	local client <close> = inet.tcp()
	client:connect(listener:getsockname())
	return waits.send(listener, client)
end

function waits.connect()
	return bounded():connect()
end

local function body()
	local listener = bounded()
	listener:bind()
	listener:listen(FULL)
	local client = bounded()
	assert(client:connect(), "a connect with room answered false")
	local ok, err = pcall(waits[wait], listener, client)
	print(format("socket stop: %s %s", wait, ok and "answered " .. tostring(err) or err))
	client:close()
	listener:close()
end

return body

