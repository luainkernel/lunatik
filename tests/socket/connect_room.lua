--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the socket connect test (see connect.sh): waits for room another thread makes.

local lunatik = require("lunatik")
local thread  = require("thread")
local unix    = require("socket.unix")
local linux   = require("linux")
local clock   = require("linux.clock")
local struct  = require("crater.struct")
local sk      = require("linux.socket")

local ACCEPT  <const> = "tests/socket/connect_accept"
local THREAD  <const> = "lunatik_accept"
local NAME    <const> = "\0lunatikroom"
-- a backlog the first connect fills
local FULL    <const> = 0
local TIMEOUT <const> = 10 -- seconds, past the accept
-- 100 ms in the nanoseconds linux.time() counts: past what a connect that finds room takes, before the accept
local WAITED  <const> = 100 * 1000000

local timeval = struct(sk.layout.timeval)

local function body()
	local listener = unix.stream(NAME)
	listener:bind()
	listener:listen(FULL)
	local peer = unix.stream(NAME)
	assert(peer:connect(), "a connect with room answered false")
	local waiting = unix.stream(NAME)
	waiting.socket:setsockopt(sk.sol.SOCKET, sk.so.SNDTIMEO_NEW, timeval:pack(TIMEOUT, 0))

	local accepter <close> = thread.run(lunatik.runtime(ACCEPT), THREAD, listener.socket)
	local start = linux.time(clock.MONOTONIC)
	local connected = waiting:connect()
	local elapsed = linux.time(clock.MONOTONIC) - start
	assert(connected == true, "a connect that waited for room answered " .. tostring(connected))
	assert(elapsed > WAITED, "the connect found room at once")
	print("socket connect: a connect that waits for room connects once an accept makes it")
end

return body

