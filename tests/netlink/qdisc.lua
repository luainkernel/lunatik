--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the netlink qdisc test (see qdisc.sh).

local netlink = require("netlink")
local lib     = require("tests.lib")
local tc      = require("tests.netlink.tc")
local pids    = require("tests.netns_pid")
local ROOT    = require("linux.tc").h.ROOT

local pack = string.pack

local HTB    <const> = 0x10000 -- 1:
local FIFO   <const> = 0x20000 -- 2:
local OTHER  <const> = 0x30000 -- 3:
local ABSENT <const> = 0x7FFFFFFF -- an ifindex no device has

local qdisc <close> = tc.open(netlink.rt.qdisc)
if qdisc == nil then
	return
end

local shaped, plain = tc.ifindex("lunatikqd0"), tc.ifindex("lunatikqd1")

local function find(ifindex, handle)
	return tc.find(qdisc:list(), ifindex, handle)
end

local htb = {ifindex = shaped, handle = HTB, kind = "htb", options = {defcls = 0x10, rate2quantum = 10}}

qdisc:add(htb)
local listed = find(shaped, HTB)
tc.holds(listed, {parent = ROOT, kind = "htb"})
tc.holds(listed.options, {defcls = 0x10, rate2quantum = 10})
print("netlink qdisc: htb added")

lib.raises("EEXIST", qdisc.add, qdisc, htb)
lib.raises("EEXIST", qdisc.add, qdisc, {ifindex = shaped, handle = OTHER, kind = "pfifo"})
lib.raises("ENOENT", qdisc.add, qdisc, {ifindex = plain, handle = OTHER, kind = "lunatik_none"})
lib.raises("ENODEV", qdisc.add, qdisc, {ifindex = ABSENT, handle = OTHER, kind = "pfifo"})
lib.raises("bad argument", qdisc.add, qdisc, {ifindex = plain, kind = "pfifo"})
print("netlink qdisc: add refusals")

local function fifo(handle, limit)
	return {ifindex = plain, handle = handle, kind = "pfifo", options = pack("=I4", limit)}
end

lib.raises("the options of kind pfifo are a string", qdisc.add, qdisc,
	{ifindex = plain, handle = FIFO, kind = "pfifo", options = {limit = 10}})
assert(find(plain, FIFO) == nil, "a refused table should add nothing")
qdisc:add(fifo(FIFO, 10))
tc.holds(find(plain, FIFO), {parent = ROOT, kind = "pfifo", options = pack("=I4", 10)})
print("netlink qdisc: string options added")

qdisc:change(fifo(FIFO, 20))
tc.holds(find(plain, FIFO), {options = pack("=I4", 20)})
qdisc:change{ifindex = plain, handle = FIFO, options = pack("=I4", 30)}
tc.holds(find(plain, FIFO), {options = pack("=I4", 30)})
print("netlink qdisc: string options changed")

lib.raises("ENOENT", qdisc.change, qdisc, fifo(OTHER, 10))
lib.raises("EINVAL", qdisc.change, qdisc, {ifindex = plain, handle = FIFO, kind = "bfifo", options = pack("=I4", 10)})
lib.raises("EINVAL", qdisc.change, qdisc, htb)
lib.raises("the options of kind nil are a string", qdisc.change, qdisc, {ifindex = plain, handle = FIFO, options = {}})
print("netlink qdisc: change refusals")

lib.raises("EINVAL", qdisc.del, qdisc, {ifindex = plain, handle = OTHER})
assert(find(plain, FIFO), "a refused del should delete nothing")
qdisc:del{ifindex = plain, handle = FIFO}
assert(find(plain, FIFO) == nil, "pfifo still listed after del")
qdisc:del{ifindex = shaped}
assert(find(shaped, HTB) == nil, "htb still listed after del")
lib.raises("ENOENT", qdisc.del, qdisc, {ifindex = shaped})
print("netlink qdisc: deleted")

if pids.fq_pie then
	qdisc:add{ifindex = plain, handle = OTHER, kind = "fq_pie"}
	local options = find(plain, OTHER).options
	assert(type(options) == "string" and #options > 0, "fq_pie's options should be listed")
	print("netlink qdisc: flagged options listed")
end

qdisc:add(htb) -- left for the test to read with tc

