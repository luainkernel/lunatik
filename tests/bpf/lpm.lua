--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the bpf longest-prefix-match map test (see run.sh).

local bpf = require("bpf")
local linux = require("linux.bpf")
local test = require("tests.lib").test
local pinned = require("tests.bpf.pinned")

local pack = string.pack

local v4path = "/sys/fs/bpf/test_map_lpm4"
local v6path = "/sys/fs/bpf/test_map_lpm6"

local function v4(length, ...)
	return pack("I4BBBB", length, ...)
end

local function v6(length, ...)
	return pack("I4>I2I2I2I2I2I2I2I2", length, ...)
end

-- a family's nested prefixes, an address under both, one under the shorter alone and one under neither
local families = {
	{name = "IPv4", path = v4path, short = v4(16, 192, 0, 0, 0), long = v4(24, 192, 0, 2, 0),
		both = v4(32, 192, 0, 2, 1), shorter = v4(32, 192, 0, 3, 1), none = v4(32, 10, 0, 0, 1)},
	{name = "IPv6", path = v6path, short = v6(32, 0x2001, 0x0db8, 0, 0, 0, 0, 0, 0),
		long = v6(48, 0x2001, 0x0db8, 1, 0, 0, 0, 0, 0), both = v6(128, 0x2001, 0x0db8, 1, 0, 0, 0, 0, 1),
		shorter = v6(128, 0x2001, 0x0db8, 2, 0, 0, 0, 0, 1), none = v6(128, 0x2001, 0x0db9, 0, 0, 0, 0, 0, 1)},
}

local function forget(trie, ...)
	for _, prefix in ipairs({...}) do
		trie:delete(prefix)
	end
end

for _, family in ipairs(families) do
	test("bpf.lpm_trie answers the longer of two nested " .. family.name .. " prefixes", function()
		local trie = bpf.lpm_trie(family.path)
		assert(trie:update(family.short, "sht"))
		assert(trie:update(family.long, "lng"))
		local both, shorter, none = trie:lookup(family.both), trie:lookup(family.shorter), trie:lookup(family.none)
		forget(trie, family.short, family.long)
		trie:close()
		assert(both == "lng", "expected the longer prefix's 'lng', got: " .. tostring(both))
		assert(shorter == "sht", "expected the shorter prefix's 'sht', got: " .. tostring(shorter))
		assert(none == nil, "expected nil for an address under no prefix")
	end)

	test("bpf.lpm_trie delete of the longer " .. family.name .. " prefix leaves the shorter", function()
		local trie = bpf.lpm_trie(family.path)
		assert(trie:update(family.short, "sht"))
		assert(trie:update(family.long, "lng"))
		local deleted = trie:delete(family.long)
		local both = trie:lookup(family.both)
		local again = trie:delete(family.long)
		forget(trie, family.short, family.long)
		trie:close()
		assert(deleted, "expected true deleting a prefix the map holds")
		assert(both == "sht", "expected the shorter prefix's 'sht', got: " .. tostring(both))
		assert(again == false, "expected false for a prefix the map does not hold")
	end)
end

test("bpf.lpm_trie next raises EOPNOTSUPP", function()
	local trie = bpf.lpm_trie(v4path)
	local short = v4(16, 192, 0, 0, 0)
	assert(trie:update(short, "sht"))
	local first, firsterr = pcall(trie.next, trie)
	local after, aftererr = pcall(trie.next, trie, short)
	forget(trie, short)
	trie:close()
	assert(not first and firsterr == "EOPNOTSUPP", "expected EOPNOTSUPP for the first prefix, got: " .. tostring(firsterr))
	assert(not after and aftererr == "EOPNOTSUPP", "expected EOPNOTSUPP after a prefix, got: " .. tostring(aftererr))
end)

test("bpf.lpm_trie update of a prefix longer than the address raises", function()
	local trie = bpf.lpm_trie(v4path)
	assert(not pcall(trie.update, trie, v4(33, 192, 0, 2, 0), "val"), "expected error for a /33 prefix")
	trie:close()
end)

test("bpf.lpm_trie update of a new prefix on a full map returns false", function()
	local trie = bpf.lpm_trie(v4path)
	local entries = trie:info().max_entries
	local inserted = 0
	for i = 1, entries do
		inserted = inserted + (trie:update(v4(32, 10, 0, 0, i), "val") and 1 or 0)
	end
	local ok, beyond = pcall(trie.update, trie, v4(32, 10, 0, 1, 0), "val")
	local overwritten = trie:update(v4(32, 10, 0, 0, 1), "new")
	for i = 1, entries do
		trie:delete(v4(32, 10, 0, 0, i))
	end
	trie:delete(v4(32, 10, 0, 1, 0))
	trie:close()
	assert(inserted == entries, "expected " .. entries .. " inserts below max_entries, got: " .. inserted)
	assert(ok and beyond == false, "expected false on a full map, got: " .. tostring(beyond))
	assert(overwritten, "expected an overwrite of a present prefix on a full map")
end)

test("bpf.lpm_trie remove raises EOPNOTSUPP", function()
	local trie = bpf.lpm_trie(v4path)
	local ok, err = pcall(trie.remove, trie, v4(16, 192, 0, 0, 0))
	assert(not ok and err == "EOPNOTSUPP", "expected EOPNOTSUPP, got: " .. tostring(err))
	trie:close()
end)

test("bpf.lpm_trie info reports the map properties", function()
	local trie = bpf.lpm_trie(v4path)
	pinned.checkinfo(trie, linux.map_type.LPM_TRIE, 8)
	trie:close()
	trie = bpf.lpm_trie(v6path)
	pinned.checkinfo(trie, linux.map_type.LPM_TRIE, 20)
	trie:close()
end)

test("bpf.lpm_trie rejects other map types", function()
	assert(not pcall(bpf.lpm_trie, "/sys/fs/bpf/test_map"), "expected error on hash map")
	assert(not pcall(bpf.hash, v4path), "expected bpf.hash to refuse a longest-prefix-match map")
end)

