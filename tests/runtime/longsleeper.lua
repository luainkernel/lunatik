--
-- SPDX-FileCopyrightText: (c) 2026 Alok Kumar Mishra
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- kernel thread body that sleeps, spawned by spawn_name.sh.

local linux = require("linux")

local TIMEOUT <const> = 10000 -- ms, past the reads spawn_name.sh makes

return function()
	linux.schedule(TIMEOUT) -- stop ends the sleep at once
end
