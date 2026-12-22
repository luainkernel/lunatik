--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- What the scripts of the netfilter release and synchronize tests share (see release.sh and synchronize.sh).

local lunatik = require("lunatik")
local linux   = require("linux")
local clock   = require("linux.clock")

local env = lunatik._ENV

local WAIT_MS <const> = 5000
local NAP_MS  <const> = 1

local releasing = {
	HOLD     = 231, -- HOLD in release.sh: the mark of the packets the holder's callback stays with
	MARK     = 232, -- MARK in release.sh: 0xe in its HIGH field and 8 below it
	HIGH     = 0xf0,
	SET      = 0x3c, -- 3 for the HIGH field, and bits outside it the mask drops
	REMARKED = 56, -- MARK with its HIGH field set to 3
	RAISED   = "netfilter release: raised on purpose",
	CONTEXT  = "softirq", -- of every runtime the test creates: each registers a hook
	ENTERED  = "netfilter_release_entered", -- the packets the holder's callback has taken
	LEFT     = "netfilter_release_left", -- and the ones it has returned from
	SEEN     = "netfilter_release_seen", -- the packet in progress as a release started
	PENDING  = "netfilter_release_pending", -- the pings before the raced hook and not yet past it
	SETS     = "netfilter_release_sets", -- the pings past it with REMARKED
	BAD      = "netfilter_release_bad", -- a mark neither the ping nor the callback gave
	FLAG     = "netfilter_synchronize_flag", -- what synchronize's callbacks read as they start
	READ     = "netfilter_synchronize_read_", -- with a CPU's id, how many of that CPU's read it set
	FLAGGED  = "netfilter_synchronize_flagged_", -- and how many of those ended
}

function releasing.microseconds()
	return linux.time(clock.MONOTONIC) // 1000
end

local microseconds = releasing.microseconds

-- keeps a callback in progress
function releasing.stay(us)
	local deadline = microseconds() + us
	while microseconds() < deadline do end
end

function releasing.await(reached, ...)
	local deadline = microseconds() + WAIT_MS * 1000
	while not reached(...) do
		if microseconds() >= deadline then
			return false
		end
		linux.schedule(NAP_MS)
	end
	return true
end

local function differs(key, value)
	return env[key] ~= value
end

-- returns as the holder's callback takes a packet, so that what follows starts with it in progress
function releasing.enter()
	assert(releasing.await(differs, releasing.ENTERED, env[releasing.ENTERED]), "no packet reached the holder")
	env[releasing.SEEN] = env[releasing.ENTERED]
end

return releasing

