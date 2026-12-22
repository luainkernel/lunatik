--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- What the scripts of the sensitive test share (see sensitive.sh).

local lunatik = require("lunatik")
local config  = require("tests.runtime.sensitive_config")

local secret = {}

function secret.protect()
	if config.sensitive then
		lunatik.sensitive()
	end
end

function secret.new(row, size)
	return string.rep(string.char(config.bytes[row]), size)
end

function secret.drop(strings)
	table.remove(strings)
	collectgarbage()
end

function secret.free(rows)
	for _, row in pairs(rows) do
		row()
		collectgarbage()
	end
end

return secret

