--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Registers a refused hook until the kernel has room for it, for the netfilter refused test (see refused.sh).

local linux     = require("linux")
local netfilter = require("netfilter")
local hook      = require("tests.netfilter.refused_hook")

local TRIES  <const> = 500
local NAP_MS <const> = 20

local ok, err = pcall(netfilter.register, hook)
if not ok then
	print("netfilter refused: waiting for room") -- REPORT in refused.sh, which then removes the chains
end
for _ = 1, TRIES do
	if ok then break end
	linux.schedule(NAP_MS)
	ok, err = pcall(netfilter.register, hook)
end
assert(ok, err)

