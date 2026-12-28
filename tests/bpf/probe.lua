--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Cases described in tests/bpf/run.sh (bpf/probe).

local bpf    = require("bpf")
local probe  = require("probe")
local systab = require("syscall.table")

local KEY     <const> = "prb"
local INDEX   <const> = string.pack("I4", 0)
local PREFIX  <const> = string.pack("I4BBBB", 24, 192, 0, 2, 0)
local REFUSAL <const> = "not allowed with IRQs disabled"

local keyed    <const> = {{"update", KEY, "irq"}, {"lookup", KEY}, {"next"}, {"remove", KEY}, {"delete", KEY}}
local indexed  <const> = {{"update", INDEX, "irqs"}, {"lookup", INDEX}, {"next"}}
local prefixed <const> = {{"update", PREFIX, "irq"}, {"lookup", PREFIX}, {"delete", PREFIX}}
local keyless  <const> = {{"push", "irq"}, {"peek"}, {"pop"}}

local lockless <const> = {close = true}
local locked   <const> = {close = true, update = true, remove = true, delete = true, push = true, peek = true, pop = true}

local types = {
	hash     = {open = bpf.hash,     path = "/sys/fs/bpf/test_map",       calls = keyed,    refused = locked},
	array    = {open = bpf.array,    path = "/sys/fs/bpf/test_map_array", calls = indexed,  refused = lockless},
	lru_hash = {open = bpf.lru_hash, path = "/sys/fs/bpf/test_map_lru",   calls = keyed,    refused = locked},
	lpm_trie = {open = bpf.lpm_trie, path = "/sys/fs/bpf/test_map_lpm4",  calls = prefixed, refused = locked},
	queue    = {open = bpf.queue,    path = "/sys/fs/bpf/test_map_queue", calls = keyless,  refused = locked},
	stack    = {open = bpf.stack,    path = "/sys/fs/bpf/test_map_stack", calls = keyless,  refused = locked},
}

-- run.sh pins it for its own case alone, where clang builds it
local spinlock = {open = bpf.array, path = "/sys/fs/bpf/test_map_spinlock/spinlock", calls = indexed, refused = locked}
if pcall(spinlock.open, spinlock.path) then
	types.spinlock = spinlock
end

local function mismatch(map, refused, method, ...)
	local ok, err = pcall(map[method], map, ...) -- a Lua caller would prefix the message with its position
	if refused[method] and ok then
		return method .. " went through"
	elseif not ok and not (refused[method] and err == REFUSAL) then
		return method .. " raised " .. tostring(err)
	end
end

local function verdict(case)
	local wrong = mismatch(case.map, case.refused, "close")
	for _, args in ipairs(case.calls) do
		wrong = wrong or mismatch(case.map, case.refused, table.unpack(args))
	end
	return wrong or "refused"
end

for _, case in pairs(types) do
	local map = case.open(case.path)
	for _, args in ipairs(case.calls) do
		map[args[1]](map, table.unpack(args, 2))
	end
	map:close()
	case.map = case.open(case.path)
end

local function pre()
	for name, case in pairs(types) do
		print(string.format("bpf probe %s: %s", name, verdict(case)))
	end
end

probe.new(systab["personality"], {pre = pre})

