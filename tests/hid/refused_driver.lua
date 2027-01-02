--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Softirq runtime of the hid refused test (see refused.sh).

local drivers = require("tests.hid.drivers")

local NAME <const> = "lunatik_hid_refused"

local function collect()
	collectgarbage()
end

collectgarbage("stop") -- a collection would release the refused driver, which hid.register must release itself

drivers.register(NAME)

local ok, err = pcall(drivers.register, NAME)
assert(not ok, "hid.register accepted a name another driver holds")
assert(err == "EBUSY", "hid.register raised something else: " .. tostring(err))

return collect

