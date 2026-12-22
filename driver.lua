--
-- SPDX-FileCopyrightText: (c) 2023-2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--

local lunatik = require("lunatik")
local device  = require("device")
local errno   = require("linux.errno")

local driver = {name = "lunatik"}

local function result(ok, ...)
	local n = select('#', ...)
	local t = {}
	for i = 1, n do
		t[i] = tostring(select(i, ...))
	end
	return tostring(ok) .. '\t' .. table.concat(t, '\t')
end

-- nothing runs until startup loads the runner and starts it, which makes the runtimes its list walks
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

local commands = {}

function commands.startup()
	_G.lunatik = lunatik -- the name the chunks reach it by
	lunatik.runner = lunatik.runner or require("lunatik.runner")
	lunatik.runner.startup()
end

function commands.shutdown()
	if lunatik.runner then
		lunatik.runner.shutdown()
	end
end

function commands.run(script, context, percpu)
	lunatik.runner.run(script, {context = context, percpu = percpu})
end

function commands.spawn(script)
	lunatik.runner.spawn(script)
end

function commands.stop(script)
	return lunatik.runner.stop(script)
end

function commands.version()
	return _LUNATIK_VERSION
end

local function command(buf)
	local words = {}
	for word in buf:gmatch("\0([^\0]*)") do
		table.insert(words, word)
	end
	local handler = commands[words[1]] or error("unknown command " .. words[1], 0)
	return handler(table.unpack(words, 2))
end

function driver:write(buf, _, file)
	if buf:sub(1, 1) == "\0" then -- Lua loads no chunk that opens with a NUL
		file.result = result(pcall(command, buf))
		return
	end
	if lunatik.lockeddown() then
		print("lunatik: /dev/lunatik: chunk refused under lockdown")
		return -errno.EPERM
	end
	local chunk, err = load(buf)
	file.result = chunk and result(pcall(chunk)) or result(false, err)
end

device.new(driver)

