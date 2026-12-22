--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the examples/cpuexporter/daemon test (see cpuexporter.sh).

local test = require("tests.lib").test

local DAEMON <const> = "examples.cpuexporter.daemon"

local samples, replies

local function nop() end

local session = {close = nop}

function session:receive()
	return "\n"
end

function session:send(reply)
	replies[#replies] = replies[#replies] .. reply
end

local server = {bind = nop, listen = nop}

function server:accept()
	table.insert(replies, "")
	return session
end

local unix = {}

function unix.stream()
	return server
end

local thread = {}

function thread.shouldstop()
	return #replies == #samples - 1
end

local cpu = {}

function cpu.online()
	return next, samples[#replies + 1]
end

function cpu.stats(id)
	return samples[#replies + 1][id] or nil -- false is a CPU gone offline since cpu.online() yielded it
end

package.loaded["socket.unix"] = unix
package.loaded.thread = thread
package.loaded.cpu = cpu

local function stats(user, idle)
	return {user = user, nice = 0, system = 0, idle = idle, iowait = 0, irq = 0, softirq = 0, steal = 0,
		guest = 0, guest_nice = 0}
end

-- the daemon takes the first sample as it loads and one more a scrape, whose replies it returns
local function scrape(...)
	samples, replies = {...}, {}
	package.loaded[DAEMON] = nil
	require(DAEMON)()
	return table.unpack(replies)
end

local function reports(reply, id, expected)
	local user = reply:match('\ncpu_usage_user{cpu="cpu' .. id .. '"} ([^\n]*)\n')
	assert(user == expected, "cpu" .. id .. " reports " .. tostring(user) .. ", not " .. tostring(expected))
end

test("a sample is a value with no timestamp", function()
	local reply = scrape({[0] = stats(0, 0)}, {[0] = stats(25, 75)})
	reports(reply, 0, "25.00")
end)

test("a CPU gone offline as the daemon loads is left out", function()
	local reply = scrape({[0] = stats(0, 0), [1] = false}, {[0] = stats(25, 75)})
	reports(reply, 0, "25.00")
	reports(reply, 1, nil)
end)

test("a CPU gone offline during a scrape is left out", function()
	local reply = scrape({[0] = stats(0, 0), [1] = stats(0, 0)}, {[0] = stats(25, 75), [1] = false})
	reports(reply, 0, "25.00")
	reports(reply, 1, nil)
end)

test("a CPU brought online is reported from its second scrape", function()
	local first, second = scrape({[0] = stats(0, 0)}, {[0] = stats(25, 75), [1] = stats(900, 100)},
		{[0] = stats(75, 125), [1] = stats(910, 190)})
	reports(first, 0, "25.00")
	reports(first, 1, nil)
	reports(second, 0, "50.00")
	reports(second, 1, "10.00")
end)

