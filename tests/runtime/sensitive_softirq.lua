--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- The string a softirq runtime builds after its call, for the sensitive test (see sensitive.sh).

local secret = require("tests.runtime.sensitive_secret")

local SIZE <const> = 1024

secret.protect()
local strings = {secret.new("softirq", SIZE)}

local function free()
	secret.drop(strings)
end

return free

