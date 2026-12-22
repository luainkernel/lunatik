--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--

-- The script the rcu.synchronize context test creates in a softirq and in a hardirq runtime (see run.sh).

local rcu    = require("rcu")
local raises = require("tests.lib").raises

raises("runtime context mismatch: rcu.synchronize needs process", rcu.synchronize)

