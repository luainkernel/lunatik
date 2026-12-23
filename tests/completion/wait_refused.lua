--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--

-- The script the completion wait test creates in a softirq and in a hardirq runtime (see run.sh).

local completion = require("completion")
local raises     = require("tests.lib").raises

local event = completion.new()
raises("runtime context mismatch: completion needs process", event.wait, event, 0)

