--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- The handlers the probe handlers scripts register, each printing the line handlers.sh counts.

local own = require("tests.probe.own")

local prints = {}

function prints.pre()
	own.print("probe handlers: pre")
end

function prints.post()
	own.print("probe handlers: post")
end

return prints

