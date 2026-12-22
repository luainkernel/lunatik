--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the completion stop cases (see run.sh).

local completion = require("completion")
local mailbox    = require("mailbox")
local wait       = require("tests.completion.stop_wait")

local TIMEOUT  <const> = 10000 -- ms, past the stop run.sh sends
local CAPACITY <const> = 64 -- bytes, for a queue nothing fills

local waits = {}

function waits.completion()
	return completion.new():wait(TIMEOUT)
end

function waits.mailbox()
	return mailbox.inbox(CAPACITY):receive(TIMEOUT)
end

local function body()
	local ok, err = pcall(waits[wait])
	print("completion stop: " .. wait .. " " .. (ok and "answered " .. tostring(err) or err))
end

return body

