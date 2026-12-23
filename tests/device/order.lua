--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the device order test (see order.sh).

local device = require("device")
local linux  = require("linux")

local driver = {name = "lunatik_order"}

function driver:open()
	linux.time()
end

device.new(driver)

