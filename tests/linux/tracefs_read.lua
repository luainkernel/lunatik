--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script that reads the state the shell wrote to tracing_on (see tracefs.sh).
--

local linux = require("linux")

local on <const> = require("tests.linux.tracefs_on").on

assert(linux.tracing() == on, "linux.tracing() does not answer " .. tostring(on))

