--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- The burst of failing opens the two runtimes of the io owner test make (see owner.sh).

local result = require("tests.io.result")

local opens = {}

local OPENS <const> = 1000

-- goes on past a wrong answer, so the other runtime keeps its race, and returns the first
function opens.burst(wrong, code, path, mode)
	for _ = 1, OPENS do
		local ok, err = pcall(result.failed, code, path, io.open(path, mode))
		wrong = wrong or not ok and err
	end
	return wrong
end

return opens

