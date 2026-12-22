--
-- SPDX-FileCopyrightText: (c) 2023-2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--

local lunatik = require("lunatik")
local device  = require("device")

local driver = {name = "lunatik"}

local function result(ok, ...)
	local n = select('#', ...)
	local t = {}
	for i = 1, n do
		t[i] = tostring(select(i, ...))
	end
	return tostring(ok) .. '\t' .. table.concat(t, '\t')
end

-- nothing runs until a chunk loads the runner and starts it, which makes the runtimes its list walks
local function running()
	local runner = package.loaded["lunatik.runner"]
	return runner and lunatik._ENV.runtimes and table.concat(runner.list(), "\n") or ""
end

-- an open that wrote nothing reads the scripts that run, so an open for reading alone can ask for them
function driver:read(len, _, file)
	local reply = file.result or result(true, running())
	file.result = reply:sub(len + 1)
	return reply:sub(1, len)
end

function driver:write(buf, _, file)
	local chunk, err = load(buf)
	file.result = chunk and result(pcall(chunk)) or result(false, err)
end

device.new(driver)

