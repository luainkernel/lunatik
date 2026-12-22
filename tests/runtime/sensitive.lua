--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Driver script for the sensitive test (see sensitive.sh).

local lunatik = require("lunatik")
local data    = require("data")
local config  = require("tests.runtime.sensitive_config")
local secret  = require("tests.runtime.sensitive_secret")

local SIZE   <const> = 1024
local PIECE  <const> = 128
local PIECES <const> = 64
local WORD   <const> = 8

secret.protect()

local function resume(context)
	local runtime <close> = lunatik.runtime("tests/runtime/sensitive_" .. context, context)
	runtime:resume()
end

local rows = {}

function rows.collected()
	secret.new("collected", SIZE)
end

function rows.vmalloc()
	secret.new("vmalloc", config.vmalloc)
end

function rows.grown()
	local pieces = {}
	for i = 1, PIECES do
		pieces[i] = secret.new("grown", PIECE)
	end
	table.concat(pieces)
end

function rows.kept()
	local buffer = data.new(config.vmalloc + config.page)
	buffer:setstring(config.vmalloc + config.offset, secret.new("kept", WORD))
	buffer:resize(config.vmalloc)
end

function rows.loaded()
	require("tests.runtime.sensitive_loaded")
end

function rows.read()
	local file <close> = assert(io.open(config.read))
	file:read("a")
end

function rows.softirq()
	resume("softirq")
end

function rows.hardirq()
	resume("hardirq")
end

secret.free(rows)

_G.held = secret.new("held", SIZE) -- which only the close of the runtime frees

