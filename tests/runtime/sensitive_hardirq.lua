--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- The block a hardirq runtime holds before its call, for the sensitive test (see sensitive.sh).

local config = require("tests.runtime.sensitive_config")
local secret = require("tests.runtime.sensitive_secret")

local strings = {secret.new("hardirq", config.vmalloc)}

local function free()
	secret.protect()
	secret.drop(strings)
end

return free

