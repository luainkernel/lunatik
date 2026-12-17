--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel side of the spawn name test, the check (see spawn_name.sh).

local lunatik = require("lunatik")

local scripts = {
	"tests/runtime/my_body",
	"tests/runtime/my-body",
	"tests/runtime/my.body",
	"tests/runtime/my-dir.d/body",
	"class",
	"tests/runtime/longsleeper",
}

for _, script in ipairs(scripts) do
	local thread = lunatik._ENV.threads[script]
	if thread then
		local task = thread:task()
		print("spawn name: " .. script .. " " .. task:pid() .. " " .. task:comm())
	end
end

