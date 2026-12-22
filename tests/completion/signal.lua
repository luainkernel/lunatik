--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the completion signal case (see run.sh).

local completion = require("completion")

local TIMEOUT <const> = 10000 -- ms, past the signal run.sh sends

local event = completion.new()
print("completion signal: waits")
local ok, err = pcall(event.wait, event, TIMEOUT)
print("completion signal: " .. (ok and "answered " .. tostring(err) or err))

