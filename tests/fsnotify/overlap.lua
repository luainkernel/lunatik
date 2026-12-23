--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the fsnotify overlap test (see overlap.sh).

local fsnotify = require("fsnotify")
local fs       = require("linux.fsnotify")

local SCRATCH <const> = "/tmp/lunatik-fsnotify"
local WATCHED <const> = SCRATCH .. "/watched"
local EXEMPT  <const> = SCRATCH .. "/exempt"
local MUTED   <const> = SCRATCH .. "/muted"
local INSIDE  <const> = MUTED .. "/inside"

local function reporter(name)
	return function (mask, event)
		print(string.format("fsnotify overlap test note: watch=%s mask=%x name=%s ino=%s dir=%s pid=%s",
			name, mask, event:name(), event:ino(), event:dir(), event:pid()))
	end
end

local other = fsnotify.watch(reporter("other"))
other:mark(EXEMPT, fs.OPEN)
other:mark(INSIDE, fs.OPEN)

local watch = fsnotify.watch(reporter("one"))
watch:mark(WATCHED, fs.OPEN)
watch:mark(SCRATCH, fs.OPEN | fs.EVENT_ON_CHILD)
watch:mark(EXEMPT, fs.MODIFY):ignore(fs.OPEN)
watch:mark(INSIDE, fs.OPEN)
watch:mark(MUTED, fs.OPEN | fs.EVENT_ON_CHILD):ignore(fs.OPEN)

