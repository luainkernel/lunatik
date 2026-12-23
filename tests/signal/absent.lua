--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--

-- Cases described in tests/signal/run.sh (signal/absent).

local signal = require("signal")
local sig    = require("linux.signal")
local pids   = require("tests.signal.pids")

local sent, reason = signal.kill(pids.absent, sig.TERM)
assert(sent == nil and reason == "ESRCH",
	"a pid no task holds should answer nil and ESRCH, got " .. tostring(sent) .. ", " .. tostring(reason))

