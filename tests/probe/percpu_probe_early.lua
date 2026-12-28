--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the percpu probe test, a call during creation (see percpu_probe.sh).

local lunatik = require("lunatik")
local linux   = require("linux")
local probe   = require("probe")
local systab  = require("syscall.table")
local own     = require("tests.probe.own")

local RELEASE <const> = "lunatik_release" -- must match RELEASE in percpu_probe.sh
local BOUND   <const> = 60000 -- ms, a hang guard alone, far above what the calls take
local TICK    <const> = 10

local cpu = lunatik.cpu() or "plain"

local function count()
	own.print("percpu probe early: cpu " .. tostring(cpu))
end

-- percpu_probe.sh creates the netdev once its calls have returned, so they all land while this body runs
local function awaitrelease()
	for _ = 1, BOUND // TICK do
		if linux.ifindex(RELEASE) then
			return true
		end
		linux.schedule(TICK)
	end
	return false
end

probe.new(systab["personality"], {pre = count})

print("percpu probe early: armed")

if not awaitrelease() then
	print("percpu probe early: gave up")
end

