--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Tells the call the case makes from another process's, for the handlers of the probed syscall (see common.sh).

local task = require("task")

local OWN <const> = "lunatik_own" -- must match OWN in common.sh

local own = {}

function own.called()
	return task.current():comm() == OWN
end

function own.print(line)
	if own.called() then
		print(line)
	end
end

return own

