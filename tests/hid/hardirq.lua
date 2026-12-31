--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the hid hardirq test (see hardirq.sh).

local hid = require("hid")

local EPROTO <const> = 71

local function probe(_, hdev)
	hdev.reports = 0
end

local function raw_event(_, hdev)
	hdev.reports = hdev.reports + 1
	return -EPROTO
end

local function remove(_, hdev)
	print(string.format("hid/hardirq: raw_event ran %d times", hdev.reports))
end

hid.register({
	name = "lunatik_hid_hardirq",
	id_table = {{bus = 0x06, vendor = 0xf055, product = 0x2379}}, -- BUS_VIRTUAL, transport.c's device alone
	probe = probe,
	raw_event = raw_event,
	remove = remove,
})

