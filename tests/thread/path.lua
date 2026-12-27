--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the thread path test (see path.sh).

local lunatik  = require("lunatik")
local data     = require("data")
local fsnotify = require("fsnotify")
local fs       = require("linux.fsnotify")
local sk       = require("linux.socket")
local unix     = require("socket.unix")
local test     = require("tests.lib").test

local SCRATCH  <const> = "/tmp/lunatik-thread-path"
local RELATIVE <const> = "file"
local FILE     <const> = SCRATCH .. "/" .. RELATIVE
local SIGNED   <const> = SCRATCH .. "/signed.lua"
local WRITTEN  <const> = SCRATCH .. "/written"
local SERVER   <const> = SCRATCH .. "/server.sock"
local BOUND    <const> = SCRATCH .. "/bound.sock"
local MAP      <const> = "/sys/fs/bpf/lunatik_thread_path"
local MODULE   <const> = "tests.thread.path_module"
local SCRIPT   <const> = "tests/thread/path_module"
local MARKER   <const> = "lunatik thread path"
local BUFSIZE  <const> = 64

local found, bpf = pcall(require, "bpf")

local watch  = fsnotify.watch(function() end)
local server = unix.dgram(SERVER)
local bound  = unix.dgram(BOUND)
local client = unix.dgram()
local peer   = unix.dgram(SERVER)

server:bind()

local function receive(sent)
	local received = server:receivefrom(BUFSIZE, sk.msg.DONTWAIT)
	assert(received == sent, "the bound socket received " .. tostring(received))
end

local function openrelative()
	local file = assert(io.open(RELATIVE))
	local read = file:read("a")
	file:close()
	assert(read == MARKER, "read " .. tostring(read))
end

local function openfile()
	local file = assert(io.open(WRITTEN, "w"))
	file:write(MARKER)
	file:close()
	file = assert(io.open(WRITTEN))
	local read = file:read("a")
	file:close()
	assert(read == MARKER, "read back " .. tostring(read))
end

local function requiremodule()
	assert(package.loaded[MODULE] == nil, MODULE .. " was loaded before the thread body")
	assert(require(MODULE) == MARKER, MODULE .. " returned something else")
end

local function loadscript()
	local loaded = lunatik.runtime(SCRIPT)
	loaded:stop()
end

local function loaddata()
	local file = data.load(FILE, BUFSIZE)
	assert(file:getstring(0) == MARKER, "data.load read " .. file:getstring(0))
end

local function markfile()
	watch:mark(FILE, fs.MODIFY)
end

local function openmap()
	bpf.hash(MAP):close()
end

local pinned = found and pcall(openmap)

local function unpinned()
	return not pinned and "bpftool pinned no map"
end

local function bindsocket()
	bound:bind()
end

local function sendserver()
	client:sendto(MARKER, SERVER)
	receive(MARKER)
end

local function connectserver()
	peer:connect()
	peer:send(MARKER)
	receive(MARKER)
end

test("path body", openrelative)

local function body()
	test("path io", openfile)
	test("path require", requiremodule)
	test("path runtime", loadscript)
	loadfile(SIGNED) -- path.sh reads from a kprobe whether its signature was found
	test("path data", loaddata)
	test("path mark", markfile)
	test("path map", openmap, unpinned)
	test("path bind", bindsocket)
	test("path send", sendserver)
	test("path connect", connectserver)
	peer:close()
	client:close()
	bound:close()
	server:close()
	watch:stop()
end

return body

