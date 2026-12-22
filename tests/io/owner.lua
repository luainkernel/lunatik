--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the io owner test (see owner.sh).

local lunatik    = require("lunatik")
local linux      = require("linux")
local thread     = require("thread")
local completion = require("completion")
local test       = require("tests.lib").test
local opens      = require("tests.io.opens")

local BODY    <const> = "tests/io/owner_body"
local NAME    <const> = "lunatik_owner"
local MISSING <const> = "/lunatik-io-missing"
local BURSTS  <const> = 200
local TIMEOUT <const> = 3000

local function missing()
	local running = completion.new()
	local other = thread.run(lunatik.runtime(BODY), NAME, running)
	local ran = running:wait(TIMEOUT)
	local wrong = false
	for _ = 1, BURSTS do
		wrong = opens.burst(wrong, "ENOENT", MISSING)
		linux.schedule(1)
	end
	other:stop()
	assert(ran, "the other thread did not run")
	assert(not wrong, wrong)
end

local function body()
	test("missing", missing)
end

return body

