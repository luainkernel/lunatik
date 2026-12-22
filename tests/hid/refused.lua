--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Resumes the softirq runtime of the hid refused test, which collects under its lock (see refused.sh).

local lunatik = require("lunatik")

local DRIVER <const> = "tests/hid/refused_driver"

lunatik._ENV.runtimes[DRIVER]:resume()

