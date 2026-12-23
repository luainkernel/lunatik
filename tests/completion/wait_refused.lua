--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--

-- The script the completion wait test creates in a softirq and in a hardirq runtime (see run.sh).

local completion = require("completion")
local mailbox    = require("mailbox")
local raises     = require("tests.lib").raises

local REFUSAL  <const> = "runtime context mismatch: completion needs process"
local CAPACITY <const> = 64
local MESSAGE  <const> = "hello"

local event = completion.new()
raises(REFUSAL, event.wait, event, 0)

local inbox = mailbox.inbox(CAPACITY)
mailbox.outbox(inbox.queue, inbox.event):send(MESSAGE)
raises(REFUSAL, inbox.receive, inbox, 0)
assert(inbox.queue:pop(CAPACITY) == string.pack("s", MESSAGE), "the refused receive took from the queue")

