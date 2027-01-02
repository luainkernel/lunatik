--
-- SPDX-FileCopyrightText: (c) 2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the device duplicate test (see duplicate.sh).

local device = require("device")

local NAME <const> = "lunatik_duplicate"

collectgarbage("stop") -- a collection would release the refused device, which device.new must release itself

device.new{name = NAME}
local ok, err = pcall(device.new, {name = NAME})
assert(not ok and err:match("EEXIST"), "device.new took a name another device holds: " .. tostring(err))

