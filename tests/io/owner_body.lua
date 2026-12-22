--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Thread body for the io owner test (see owner.sh).

local linux  = require("linux")
local thread = require("thread")
local test   = require("tests.lib").test
local opens  = require("tests.io.opens")

local DIR <const> = "/"

local function directory()
	local wrong = false
	repeat
		wrong = opens.burst(wrong, "EISDIR", DIR, "w")
		linux.schedule(1)
	until thread.shouldstop()
	assert(not wrong, wrong)
end

local function body(running)
	running:complete()
	test("directory", directory)
end

return body

