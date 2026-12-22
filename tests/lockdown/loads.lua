--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the lockdown test (see run.sh).
--

local MODULE <const> = "tests.lockdown.unsigned"
local PATH   <const> = "/lib/modules/lua/tests/lockdown/unsigned.lua"

local function report(route, loaded, message)
	print(string.format("lockdown: %s: %s", route, loaded and "loaded" or message:gsub("%s+", " ")))
end

report("require", pcall(require, MODULE))
report("loadfile", loadfile(PATH))
report("dofile", pcall(dofile, PATH))

