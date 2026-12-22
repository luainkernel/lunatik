--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- The INET LOCAL_OUT hook the scripts of the netfilter refused test register (see refused.sh).

local nf    = require("linux.nf")
local hooks = require("tests.netfilter.hooks")

local MARK <const> = 248

local function accept()
	return nf.action.ACCEPT
end

local hook = hooks.localout(accept, MARK)
hook.pf = nf.proto.INET -- registered on IPv4, then on IPv6

return hook

