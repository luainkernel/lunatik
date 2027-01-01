--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the notifier replay test (see replay.sh).

local notifier = require("notifier")
local netdev   = require("linux.netdev").cmd
local notify   = require("linux.notify")

local events = {[netdev.REGISTER] = "register", [netdev.UP] = "up", [netdev.UNREGISTER] = "unregister"}

local loading = true

local function refuse(event, name)
	if event == netdev.REGISTER and name == "replay0" then
		return notify.BAD
	end
end

local function cb(event, name)
	local kind = events[event]
	if kind then
		print(string.format("replay: %s %s %s", kind, name, tostring(loading)))
	end
	return notify.OK
end

local registered = pcall(notifier.netdevice, refuse)
print("replay: registered " .. tostring(registered))

notifier.netdevice(cb)
loading = false

