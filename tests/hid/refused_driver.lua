--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Softirq runtime of the hid refused test (see refused.sh).

local drivers = require("tests.hid.drivers")

local NAME <const> = "lunatik_hid_refused"

local function refused()
	local ok, err = pcall(drivers.register, NAME)
	assert(not ok, "hid.register accepted a name another driver holds")
	assert(err == "EBUSY", "hid.register raised something else: " .. tostring(err))
end

local function collect()
	while true do
		collectgarbage()
		coroutine.yield()
	end
end

drivers.register(NAME)

refused()
collectgarbage() -- releases the refused driver on this task, which runs the body
collectgarbage() -- frees the data object that release detached

collectgarbage("stop") -- a step in the body would release the next refused driver on this task too
refused()

return collect

