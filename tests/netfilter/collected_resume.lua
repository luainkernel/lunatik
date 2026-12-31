--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Resumes the runtimes of the netfilter collected test, which collect under their locks (see collected.sh).

local lunatik = require("lunatik")

local RAISED <const> = "tests/netfilter/collected"

lunatik._ENV.runtimes[RAISED]:resume()

