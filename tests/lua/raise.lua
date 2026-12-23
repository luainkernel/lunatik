--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the lua/raise test (see run.sh).
--

local test = require("tests.lib").test

test("a skip", function()
	error("ENOENT", 0)
end, function(err)
	return err == "ENOENT" and "raised as is"
end)

test("a raise of true", function()
	error(true)
end)

test("a raise with no position", function()
	error("ELOOP", 0)
end)

test("a memory error", function()
	error("not enough memory", 0)
end)

