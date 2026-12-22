--
-- SPDX-FileCopyrightText: (c) 2023-2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--

local device = require("device")
local errno  = require("linux.errno")
local raw    = require("socket.raw")

local MTU       = 1500
local INTERRUPTED <const> = "ERESTARTSYS"

local s = require("linux.stat")
local tap = {name = "tap", mode = s.IRUGO}

local socket = raw.new()

function tap:read()
	local ok, frame = pcall(socket.receive, socket, MTU)
	if not ok then
		if frame == INTERRUPTED then
			return -errno.EINTR
		end
		error(frame, 0)
	end
	local dst, src, ethtype = string.unpack(">I6I6I2", frame)
	return string.format("%X\t%X\t%X\t%d\n", dst, src, ethtype, #frame)
end

device.new(tap)

