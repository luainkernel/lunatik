--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Stops a hook and registers it again, for the netfilter collected test (see collected.sh).

local lunatik   = require("lunatik")
local netfilter = require("netfilter")
local hooks     = require("tests.netfilter.hooks")

local MARK          <const> = 249
local REGISTRATIONS <const> = 4

local cpu = lunatik.cpu()
if cpu ~= nil and cpu ~= 0 then return end

local options = hooks.localout(hooks.accept, MARK)
local hook = netfilter.register(options)
for _ = 2, REGISTRATIONS do
	hook:stop()
	hook = netfilter.register(options)
end
collectgarbage() -- the finalizers of the handles replaced
collectgarbage() -- those of their skbs
print("tests/netfilter/collected_again: " .. (cpu and 1 or REGISTRATIONS)) -- a plain runtime keeps each hook

