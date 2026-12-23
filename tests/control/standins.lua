--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the control status test (see status.sh): a device for each driver it stands for.

local device = require("device")
local errno  = require("linux.errno")
local core   = require("lunatik")

local function read(driver, len, _, file)
	local reply = file.reply or driver.unwritten or ""
	file.reply = reply:sub(len + 1)
	return reply:sub(1, len)
end

local commands = {name = "lunatik_commands", read = read, unwritten = "true\ttests/control/idle"}

function commands:write(buf, _, file)
	file.reply = buf:sub(1, 1) == "\0" and "true\t" or "false\tchunk refused"
end

local chunks = {name = "lunatik_chunks", read = read}

local function shutdown()
	print("standins: shutdown")
end

lunatik = {runner = {shutdown = shutdown}} -- the globals the chunks run with

function chunks:write(buf, _, file)
	-- make install installs this script, and signed with the rest it would load what root writes
	if core.lockeddown() then return -errno.EPERM end
	local chunk, err = load(buf)
	if chunk then chunk() end
	file.reply = chunk and "true\t" or "false\t" .. err
end

device.new(commands)
device.new(chunks)

