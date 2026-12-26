--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the hid context test (see context.sh).

local lunatik = require("lunatik")
local drivers = require("tests.hid.drivers")
local test    = require("tests.lib").test

local RECEIVER <const> = "tests/hid/context_recv"
local REFUSAL  <const> = "not allowed once the runtime is armed"
local MISMATCH <const> = "runtime context mismatch"

-- a runtime is armed past its body, which is the state a callback runs in; resume reaches it
local function armed(context)
	local runtime <close> = lunatik.runtime(RECEIVER, context)
	local ok, err = pcall(runtime.resume, runtime)
	assert(not ok, "an armed " .. context .. " runtime registered a driver")
	assert(err:match(REFUSAL), "an armed " .. context .. " runtime raised something else: " .. err)
end

test("hid.register refuses an armed softirq or hardirq runtime", function()
	armed("softirq")
	armed("hardirq")
end)

test("hid.register refuses a process runtime", function()
	local ok, err = pcall(drivers.register, "lunatik_hid_process")
	assert(not ok, "a process runtime registered a driver")
	assert(err:match(MISMATCH), "a process runtime raised something else: " .. err)
end)

