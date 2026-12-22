--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Catches the refusal of a hook past the kernel's limit, for the netfilter refused test (see refused.sh).

local netfilter = require("netfilter")
local hook      = require("tests.netfilter.refused_hook")
local raises    = require("tests.lib").raises

raises("E2BIG", netfilter.register, hook)
collectgarbage() -- frees the skb of the refused registration

