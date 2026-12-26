--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- The links that hold a script's compiled programs on its device, by their pins under the script's
-- root, over luaebpf.loader. The CLI, bin/lunatik, requires it as lunatik.links.

local shell = require("luaebpf.shell")

local links = {}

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

-- answers the message of a link that stays and does not raise it, since a stop goes on past it
function links.takedown(root)
	return detach(list(root))
end

return links

