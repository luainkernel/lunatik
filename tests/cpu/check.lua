--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Assertions shared by the cpu scripts (see run.sh).

local cpu = require("cpu")

local counts <const> = {possible = cpu.num_possible, present = cpu.num_present, online = cpu.num_online}
local refused <const> = {-2, cpu.maxid() + 1, 1 << 32, math.maxinteger, math.mininteger}

local check = {}

local function walk(mask)
	local count, last = 0, nil
	for id in cpu[mask]() do
		assert(last == nil or id > last, "cpu." .. mask .. "() yielded " .. id .. " after " .. tostring(last))
		count, last = count + 1, id
	end
	return count, last
end

local function refuses(mask)
	local step = cpu[mask]()
	for _, id in ipairs(refused) do
		local ok, err = pcall(step, nil, id)
		assert(not ok, "cpu." .. mask .. "()'s step accepted " .. id)
		assert(err:match("out of bounds"),
			"cpu." .. mask .. "()'s step given " .. id .. " raised something else: " .. err)
	end
end

function check.counts()
	for mask, count in pairs(counts) do
		local yielded, expected = walk(mask), count()
		assert(yielded == expected, "cpu." .. mask .. "() yielded " .. yielded .. " ids, its count is " .. expected)
	end
end

function check.maxid()
	local _, last = walk("possible")
	local maxid = cpu.maxid()
	assert(last == maxid, "the last possible CPU is " .. last .. ", cpu.maxid() is " .. maxid)
end

function check.bounds()
	for mask in pairs(counts) do
		refuses(mask)
	end
end

function check.stats()
	for id in cpu.online() do
		local stats = cpu.stats(id)
		assert(type(stats.user) == "number", "cpu.stats(" .. id .. ") has no user time")
		assert(type(stats.idle) == "number", "cpu.stats(" .. id .. ") has no idle time")
	end
end

return check

