--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- What the kernel-side scripts of the netlink qdisc and class tests share.

local netlink = require("netlink")
local pids    = require("tests.netns_pid")

local tc = {}

function tc.open(class)
	local reached, session = pcall(class, pids.holder)
	if not reached and session == "EOPNOTSUPP" then
		print("netlink tc: a task's namespace is refused: EOPNOTSUPP") -- the test's .sh skips on this line
		return nil
	end
	assert(reached and session, "the test's namespace should be reached, got " .. tostring(session))
	return session
end

function tc.ifindex(name)
	local link <close> = netlink.rt.link(pids.holder)
	for _, record in ipairs(link:list()) do
		if record.name == name then
			return record.ifindex
		end
	end
	error("no device named " .. name)
end

function tc.find(records, ifindex, handle)
	for _, record in ipairs(records) do
		if record.ifindex == ifindex and record.handle == handle then
			return record
		end
	end
end

function tc.holds(record, expected)
	assert(record, "record not listed")
	for field, value in pairs(expected) do
		assert(record[field] == value,
			string.format("%s should be %s, got %s", field, tostring(value), tostring(record[field])))
	end
end

return tc

