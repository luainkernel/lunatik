--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the cpu ids test (see run.sh).

local check = require("tests.cpu.check")
local test  = require("tests.lib").test

test("each iterator yields its CPUs in ascending order, as many as its count", check.counts)
test("maxid is the last possible CPU", check.maxid)
test("each iterator's step refuses an id outside the possible ones", check.bounds)

