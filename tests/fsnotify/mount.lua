--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the fsnotify kinds test (see kinds.sh).

local fsnotify = require("fsnotify")
local fs       = require("linux.fsnotify")

local MOUNT  <const> = "/tmp/lunatik-fsnotify/mnt"
local EXEMPT <const> = MOUNT .. "/exempt"

local function reporter(name)
	return function (_, event)
		print(string.format("fsnotify kinds test: %s open %s", name, event:path() or "?"))
	end
end

fsnotify.watch(reporter("other")):mark(EXEMPT, fs.OPEN)

local watch = fsnotify.watch(reporter("mount"))
watch:mark(MOUNT, fs.OPEN, "mount")
watch:mark(EXEMPT, fs.MODIFY):ignore(fs.OPEN)

