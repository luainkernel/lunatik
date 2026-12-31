--
-- SPDX-FileCopyrightText: (c) 2023-2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Lunatik's kernel modules, over modprobe, rmmod and what the kernel shows of each under /sys/module.
-- The CLI, bin/lunatik, requires it as lunatik.modules.

local config = require("lunatik.config")

local SYSFS <const>   = "/sys/module/"
local BARRIER <const> = SYSFS .. "rcutree/parameters/do_rcu_barrier"

local modules = {}

-- a program that lunatik run attached holds each of these whose function it calls until the kernel frees it
local called = {"luatc", "luaxdp"}

local function sh(command, module, loaded)
	local op = loaded and "&&" or "||"
	return os.execute(string.format("MODULE=%s;grep -wq $MODULE /proc/modules %s%s", module, op, command))
end

local function readall(handle)
	local file <close> = handle
	return file and file:read("a") or ""
end

local function attribute(name, file)
	return readall(io.open(SYSFS .. name .. "/" .. file))
end

local function refcount(name)
	return tonumber(attribute(name, "refcnt"))
end

function modules.load()
	for _, name in ipairs(config.modules) do
		sh("modprobe $MODULE", name)
	end
end

function modules.loaded()
	local names = {}
	for name in readall(io.popen("ls " .. SYSFS .. "lunatik/holders 2>/dev/null && echo lunatik")):gmatch("%S+") do
		table.insert(names, name)
	end
	return names
end

function modules.stale()
	local stale = {}
	for _, name in ipairs(modules.loaded()) do
		local loaded = attribute(name, "srcversion"):match("%S*")
		local info = readall(io.popen("modinfo " .. name .. " 2>/dev/null")) -- OpenWrt's modinfo takes no option
		local installed = info:match("\nsrcversion:%s*(%S+)") or ""
		if loaded ~= installed then
			table.insert(stale, name)
		end
	end
	return stale
end

function modules.status()
	for _, name in ipairs(config.modules) do
		sh("echo $MODULE is loaded || echo $MODULE is not loaded", name, true)
	end
	for _, name in ipairs(modules.stale()) do
		print(name .. " is not the installed build")
	end
end

local function sweep()
	local removed = 0
	for _, name in ipairs(modules.loaded()) do
		if refcount(name) == 0 and sh("rmmod $MODULE", name, true) then
			removed = removed + 1
		end
	end
	return removed
end

local function remove_unused()
	repeat until sweep() == 0
end

local function anyloaded(names)
	for _, name in ipairs(names) do
		if refcount(name) then return true end
	end
	return false
end

-- returns once the RCU callbacks queued before it have run
function modules.flush()
	local barrier <close> = io.open(BARRIER, "w")
	if barrier then barrier:write("1") end -- v6.7 and later: v6.6 has no such parameter
end

function modules.unload()
	modules.flush() -- the last put of a compiled program frees it after a callback
	remove_unused()
	-- the callback leaves the put of a called module to a work item, which no barrier waits for
	if anyloaded(called) then
		os.execute("sleep 1")
		remove_unused()
	end
end

return modules

