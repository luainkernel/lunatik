--
-- SPDX-FileCopyrightText: (c) 2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the probe nested test, a registration the kernel refuses (see nested.sh).

local probe = require("probe")

local UNKNOWN <const> = "lunatik_no_such_symbol"

local held = setmetatable({}, {__mode = "k"})

local function nop() end

local function attempt(post)
	local handlers = {post = post}
	held[handlers] = true
	local _, err = pcall(probe.new, UNKNOWN, handlers)
	return err
end

-- percpu runtimes share one probe per symbol: the second call gets the kernel's error only if the first left none
local first, second = attempt(), attempt(nop)
collectgarbage()
print("probe refused: " .. tostring(first) .. " " .. tostring(second) .. (next(held) == nil and " dropped" or " kept"))

