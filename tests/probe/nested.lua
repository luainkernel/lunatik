--
-- SPDX-FileCopyrightText: (c) 2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the probe nested test: every runtime that runs it calls probe.new near the
-- limit on nested C calls (see nested.sh).

local nest = require("tests.probe.nest")

collectgarbage("stop") -- a collected probe object would unregister a kprobe its call left behind

nest.register()

