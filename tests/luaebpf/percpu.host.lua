--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Prints the sum over every possible CPU of the u64 under a 4-byte key of a pinned per-CPU map, and
-- each CPU's value after it, for the percpu case (see percpu.sh).

local values = assert(require("luaebpf.loader").lookup(arg[1], tonumber(arg[2])))
assert(type(values) == "table", "the map is not per-CPU")
local sum, each = 0, {}
for cpu, value in ipairs(values) do
	local n = string.unpack("=I8", value)
	sum = sum + n
	each[cpu] = n
end
print(sum .. "\t" .. table.concat(each, " "))

