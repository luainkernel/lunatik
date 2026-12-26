--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the device file test (see file.sh).

local device = require("device")
local errno  = require("linux.errno")

local SEP    <const> = ","
local RAISED <const> = "raised"

local files  = {name = "lunatik_files"}
local closed = {name = "lunatik_closed"}
local opened = 0
local released = {}

local unopened = {name = "lunatik_unopened"}
local left     = {name = "lunatik_left"}
local answers  = {-errno.EBUSY, errno.EBUSY} -- the second is not an errno, and the open past them raises
local failed   = setmetatable({}, {__mode = "k"})

function files:open(file)
	opened = opened + 1
	file.id = opened
end

function files:write(buf, _, file)
	file.data = buf
end

function files:read(_, _, file)
	local data = file.data or ""
	file.data = nil
	return data
end

function files:release(file)
	table.insert(released, file.id)
end

function closed:read(_, off)
	return table.concat(released, SEP):sub(off + 1)
end

function unopened:open(file)
	failed[file] = true
	return table.remove(answers, 1) or error(RAISED, 0)
end

function left:read(_, off)
	collectgarbage()
	local count = 0
	for _ in pairs(failed) do
		count = count + 1
	end
	return tostring(count):sub(off + 1)
end

device.new(files)
device.new(closed)
device.new(unopened)
device.new(left)

