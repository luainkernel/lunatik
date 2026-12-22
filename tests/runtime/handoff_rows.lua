--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- The rows of the hand-off test beside its softirq case (see handoff.sh).

local lunatik = require("lunatik")
local data    = require("data")
local lib     = require("tests.lib")
local handoff = require("tests.runtime.handoff")

local RECV <const> = "tests/runtime/handoff_recv"
local NONE <const> = "tests/runtime/handoff_none"
local ORDER <const> = "tests/runtime/handoff_order"
local REFUSED <const> = "tests/runtime/handoff_refused"
local PREEMPT_RT <const> = "hardirq runtime not allowed on PREEMPT_RT"

local key = handoff.key()
local child <close> = lunatik.runtime(NONE)

lib.test("handoff/process", function ()
	lunatik.runtime(RECV, "process", key):stop()
	lunatik.runtime(ORDER, nil, data.new(1), key):stop()
end)

lib.test("handoff/hardirq", function ()
	lunatik.runtime(RECV, "hardirq", key):stop()
end, function (err)
	return tostring(err):find(PREEMPT_RT, 1, true) and "PREEMPT_RT creates no hardirq runtime"
end)

lib.test("handoff/percpu", function ()
	lunatik.percpu(RECV, "softirq", key):stop()
end)

lib.test("handoff/none", function ()
	lunatik.runtime(NONE):stop()
	lunatik.runtime(NONE, "softirq"):stop()
	lunatik.percpu(NONE):stop()
end)

local refusals = {
	{"#4", "invalid object", "process", key, 42},
	{"#3", "cannot share SINGLE object", "process", data.new(4, "single")},
	{"", "'lunatik.runtime': process-context class in interrupt-context runtime", "softirq", child},
}

lib.test("handoff/refused", function ()
	for _, create in ipairs({lunatik.runtime, lunatik.percpu}) do
		for _, refusal in ipairs(refusals) do
			local position, message = refusal[1], refusal[2]
			local ok, err = pcall(create, REFUSED, table.unpack(refusal, 3))
			assert(not ok, "no raise where " .. message .. " was expected")
			assert(err:find(message, 1, true) and err:find(position, 1, true),
				"raised " .. err .. " where " .. position .. " " .. message .. " was expected")
		end
	end
end)

