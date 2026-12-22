--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Driver script for the deferred test, two children one atomic writer drops in one resume (see deferred.sh).

local lunatik    = require("lunatik")
local rcu        = require("rcu")
local completion = require("completion")
local deferred   = require("tests.runtime.deferred")

local CHILD <const> = "tests/runtime/deferred_waiter"
local OWN   <const> = "tests/runtime/deferred.own"
local OTHER <const> = "tests/runtime/deferred.other"

local env = lunatik._ENV

local function spawn(own, other)
	env[OWN], env[OTHER] = own, other
	return lunatik.runtime(CHILD)
end

local first, second = completion.new(), completion.new()
local entries = rcu.table()
entries.child = spawn(first, second)
entries.peer = spawn(second, first)
env[OWN], env[OTHER] = nil, nil

deferred.write(entries, "softirq")

