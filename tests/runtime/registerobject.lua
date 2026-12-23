--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the runtime/registerobject test (see registerobject.sh).

local device = require("device")

local driver = {name = "lunatik_registerobject"}

function driver:read()
	self.second = self.second or device.new{name = "lunatik_registerobject_second"}
	return ""
end

device.new(driver)

