--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the linux.tracing test against tracefs (see tracefs.sh).
--

local linux = require("linux")

linux.tracing(require("tests.linux.tracefs_on").on)

