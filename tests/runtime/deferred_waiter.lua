--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Child script for the deferred test (see deferred.sh): its finalizer waits for the other child's.

local env = require("lunatik")._ENV

local TIMEOUT <const> = 3000 -- ms, under the 5 s deferred.sh polls for the reports

local own   = env["tests/runtime/deferred.own"]
local other = env["tests/runtime/deferred.other"]

local function finalize()
	own:complete()
	print("deferred test: " .. (other:wait(TIMEOUT) and "met" or "missed") .. " the other close")
end

sentinel = setmetatable({}, {__gc = finalize})

