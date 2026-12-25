--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side device of the io reopen test (see run.sh).

local device = require("device")
local errno  = require("linux.errno")

local single = {name = "lunatik_io_test"}
local taken = false

function single:open()
	if taken then
		return -errno.EBUSY
	end
	taken = true
end

function single:release()
	taken = false
end

device.new(single)

