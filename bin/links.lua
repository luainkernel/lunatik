--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- The links that hold a script's compiled programs on its devices, over luaebpf.loader: their pins
-- under the script's root, the devices they name and the place of each on a tcx chain. The CLI,
-- bin/lunatik, requires it as lunatik.links.

local shell = require("luaebpf.shell")

local PIN <const> = "%s/%s-%s-link"

local links = {}

-- the message is the user's, with no position in this file, which assert puts before it
local function must(value, err)
	if value == nil then error(err, 0) end
	return value
end

-- the module links libbpf, which only a script with a compiled program needs
local function loader()
	return require("luaebpf.loader")
end

-- a directory under a root is another script's root, as tests/xdp/pass's is under tests
function links.pins(root)
	local found = {}
	-- a name can spell another root's pin, which ls here refuses with a slash after it
	local names = shell.read("ls -p -- " .. shell.quote(root .. "/")) or ""
	for name in names:gmatch("[^\n]+") do
		if name:sub(-1) ~= "/" then table.insert(found, root .. "/" .. name) end
	end
	return found
end

local function list(root)
	local found = {}
	for _, pin in ipairs(links.pins(root)) do
		if pin:match("%-link$") then table.insert(found, pin) end
	end
	return found
end

-- removing a link's pin alone leaves its detach to a work item, after the command has returned
function links.detach(pin)
	return loader().detach(pin)
end

local function detach(found)
	for _, pin in ipairs(found) do
		local detached, err = links.detach(pin)
		if not detached then return err end
	end
end

local function release(found)
	local failure = detach(found)
	for _, pin in ipairs(found) do
		os.remove(pin)
	end
	return failure
end

-- answers the message of a link that stays and does not raise it, since a stop goes on past it
function links.takedown(root)
	return detach(list(root))
end

-- bpffs refuses a dot, and no device's name holds a %
local function spell(device)
	return (device:gsub("%.", "%%"))
end

-- a program's name holds no hyphen, so the first one of a pin ends it and the device follows
local function devices(root)
	local held = {}
	for _, pin in ipairs(list(root)) do
		local device = pin:match("/[^/-]+%-([^/]+)%-link$")
		if device then
			held[device] = held[device] or {}
			table.insert(held[device], pin)
		end
	end
	return held
end

-- the pins list by name, and the links' ids rise in the order the file declares the programs
local function read(found)
	local programs = {}
	for _, pin in ipairs(found) do
		local link = must(loader().linkinfo(pin))
		link.id = must(loader().linkid(pin))
		link.name = pin:match("/([^/-]+)[^/]*$")
		table.insert(programs, link)
	end
	table.sort(programs, function(one, other) return one.id < other.id end)
	return programs
end

local function neighbor(place, device)
	local ids, hook = {}, nil
	for _, link in ipairs(read(devices(place.root)[spell(device)] or {})) do
		ids[link.id] = true
		hook = hook or link.hook -- the loader takes one link to go beside, which is on one hook's chain
	end
	local found
	for _, program in ipairs(hook and must(loader().chain(device, hook)) or {}) do
		if ids[program.link] and not (found and place.where == "before") then found = program.link end
	end
	return found or error(string.format("couldn't attach %s: %s has no program at %s's tcx ingress or egress",
		place.script, place.other, device), 0)
end

-- place is {script = <the one attached>, where = <"before" or "after">, other = <the script to go beside>,
-- root = <its root>}, script alone the end of the chain; what is attached before a failure stays
function links.attach(programs, root, named, place)
	for _, device in ipairs(named) do
		must(programs:attach(root, device, place.where, place.root and neighbor(place, device)))
	end
end

-- each goes after the one before it: programs each put first would run in the reverse of their file's order
local function adopt(programs, root, device, where, relative)
	local previous = {}
	for _, link in ipairs(programs) do
		local hook = link.hook or link.type
		local pin = PIN:format(root, link.name, spell(device))
		local last = previous[hook]
		must(loader().link(link.program, hook, device, pin, last and "after" or where, last or relative))
		previous[hook] = link.hook and must(loader().linkid(pin))
	end
	return true
end

-- an attach cut short leaves its device with fewer links than the run loaded programs
local function loaded(held)
	local fullest = {}
	for _, found in pairs(held) do
		if #found > #fullest then fullest = found end
	end
	local programs = read(fullest)
	programs.attach = adopt
	return programs
end

local function standing(script, root)
	local held = root and devices(root) or {}
	if next(held) == nil then error(script .. " is not running on any device", 0) end
	return held
end

-- puts the programs the run holds on more devices, all of them or none
function links.extend(script, root, named, place)
	local held = standing(script, root)
	for _, device in ipairs(named) do
		if held[spell(device)] then error(script .. " is already running on " .. device, 0) end
	end
	local attached, err = pcall(links.attach, loaded(held), root, named, place)
	if not attached then
		local made = devices(root)
		for _, device in ipairs(named) do
			release(made[spell(device)] or {})
		end
		error(err, 0)
	end
end

-- takes the run off the devices, all of them named before the first is left
function links.leave(script, root, named)
	local held = standing(script, root)
	local leaving = {}
	for _, device in ipairs(named) do
		local spelled = spell(device)
		table.insert(leaving, held[spelled] or error(script .. " is not running on " .. device, 0))
		held[spelled] = nil
	end
	if next(held) == nil then
		error("detach would leave " .. script .. " on no device; lunatik stop takes it down", 0)
	end
	local failure
	for _, found in ipairs(leaving) do
		failure = release(found) or failure
	end
	if failure then error(failure, 0) end
end

return links

