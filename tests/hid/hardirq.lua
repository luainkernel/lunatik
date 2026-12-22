--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the hid hardirq test (see hardirq.sh).

local hid     = require("hid")
local fifo    = require("fifo")
local drivers = require("tests.hid.drivers")

local EPROTO <const> = 71

local queue = fifo.new(16)

local function seen(_, hdev)
	hdev.seen = hdev.seen + 1
end

-- a fifo's close raises with IRQs off, so it tells how the runtime's lock was taken
local function probe(_, hdev)
	hdev.seen = 1
	hdev.irqs = pcall(queue.close, queue) and "on" or "off"
end

local function raw_event(driver, hdev)
	seen(driver, hdev)
	return -EPROTO
end

local function remove(driver, hdev)
	seen(driver, hdev)
	print(string.format("hid/hardirq: %d callbacks, probe with IRQs %s", hdev.seen, hdev.irqs))
end

local function scope()
	local closed <close> = drivers.register("lunatik_hid_closed")
end

scope()

hid.register({
	name = "lunatik_hid_hardirq",
	id_table = {{bus = 0x06, vendor = 0xf055, product = 0x2379}}, -- BUS_VIRTUAL, transport.c's device alone
	probe = probe,
	report_fixup = seen,
	raw_event = raw_event,
	remove = remove,
})

