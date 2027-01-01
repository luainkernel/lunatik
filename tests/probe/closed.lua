--
-- SPDX-FileCopyrightText: (c) 2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the probe nested test: with the collector stopped, makes one probe.new call that
-- the kernel refuses (see nested.sh).

local probe = require("probe")

collectgarbage("stop") -- a collection would release the refused probe object, which probe.new must release itself
pcall(probe.new, "lunatik_no_such_symbol", {})

