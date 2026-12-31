--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the runtime/registerobject test (see registerobject.sh).

local device   = require("device")
local fsnotify = require("fsnotify")
local atdepths = require("tests.lib").atdepths

local refused = setmetatable({}, {__mode = "k"})

local function attempt()
	local token = {}
	local callback = function () return token end -- a closure of its own, which the collector can take

	local ok, watch = pcall(fsnotify.watch, callback)
	if ok then
		watch:stop()
	else
		refused[callback] = true
	end
end

local function descend()
	attempt()
	pcall(descend)
end

local function countrefused()
	local count = 0
	for _ in pairs(refused) do
		count = count + 1
	end
	return count
end

local driver = {name = "lunatik_registerobject"}

function driver:read()
	if self.answered then
		return ""
	end

	atdepths(descend)
	collectgarbage()
	self.answered = true
	return tostring(countrefused())
end

device.new(driver)

