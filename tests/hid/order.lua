--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the hid order test (see order.sh).

local hid   = require("hid")
local linux = require("linux")

local BUS     <const> = 0x03   -- BUS_USB
local VENDOR  <const> = 0xf055 -- the peer's device carries it, and no other device on the hid bus does
local PRODUCT <const> = 0x0001

local function probe()
	linux.time()
end

hid.register({
	name = "lunatik_hid_order",
	id_table = {{bus = BUS, vendor = VENDOR, product = PRODUCT}},
	probe = probe,
})

