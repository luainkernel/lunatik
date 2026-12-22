--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the netlink class test (see class.sh).

local netlink = require("netlink")
local lib     = require("tests.lib")
local tc      = require("tests.netlink.tc")
local pids    = require("tests.netns_pid")
local ROOT    = require("linux.tc").h.ROOT

local pack, unpack = string.pack, string.unpack

local HTB     <const> = 0x10000 -- 1:
local TOP     <const> = 0x10001 -- 1:1
local LEAF    <const> = 0x10010 -- 1:10
local WIDE    <const> = 0x10020 -- 1:20
local NONE    <const> = 0x10030 -- 1:30, never added
local DRR     <const> = 0x20000 -- 2:
local DEFICIT <const> = 0x20001 -- 2:1
local FIFO    <const> = 0x30000 -- 3:
local CODEL   <const> = 0x40000 -- 4:
local ABSENT  <const> = 0x7FFFFFFF -- an ifindex no device has

local RATE <const> = 1000000    -- 8 Mbit/s
local GIGA <const> = 5000000000 -- past the u32 of tc_ratespec
local U32  <const> = 0xFFFFFFFF

local class <close> = tc.open(netlink.rt.class)
if class == nil then
	return
end
local qdisc <close> = netlink.rt.qdisc(pids.holder)

local shaped, plain = tc.ifindex("lunatikcl0"), tc.ifindex("lunatikcl1")

local function find(handle)
	return tc.find(class:list{ifindex = shaped}, shaped, handle)
end

local function htb(handle, options, parent)
	return {ifindex = shaped, handle = handle, parent = parent, kind = "htb", options = options}
end

qdisc:add{ifindex = shaped, handle = HTB, kind = "htb", options = {defcls = 0x10, rate2quantum = 10}}

class:add(htb(TOP, {rate = 2 * RATE}))
class:add(htb(LEAF, {rate = RATE, ceil = 2 * RATE, buffer = 25000, cbuffer = 12500, quantum = 3000, prio = 3}, TOP))
local top, leaf = find(TOP), find(LEAF)
tc.holds(top, {parent = ROOT, kind = "htb"})
tc.holds(top.options, {rate = 2 * RATE, ceil = 2 * RATE})
assert(top.options.level > 0, "a class with one under it should have a level")
tc.holds(leaf, {parent = TOP, kind = "htb"})
tc.holds(leaf.options, {rate = RATE, ceil = 2 * RATE, buffer = 25000, cbuffer = 12500, quantum = 3000, prio = 3,
	level = 0})
print("netlink class: added")

lib.raises("EEXIST", class.add, class, htb(LEAF, {rate = RATE}, TOP))
lib.raises("EINVAL", class.add, class, htb(NONE, {rate = 0}, TOP))
lib.raises("ENOENT", class.add, class, htb(DEFICIT, {rate = RATE}))
lib.raises("EINVAL", class.add, class, htb(NONE, {}, TOP))
lib.raises("the options of kind drr are a string", class.add, class,
	{ifindex = shaped, handle = NONE, kind = "drr", options = {}})
assert(find(NONE) == nil, "a refused add should add nothing")
print("netlink class: add refusals")

class:add(htb(WIDE, {rate = GIGA, ceil = GIGA + 1}, TOP))
tc.holds(find(WIDE).options, {rate = GIGA, ceil = GIGA + 1})
class:change(htb(WIDE, {rate = U32, ceil = U32 + 1}))
tc.holds(find(WIDE).options, {rate = U32, ceil = U32 + 1})
class:del{ifindex = shaped, handle = WIDE}
print("netlink class: 64-bit rates")

class:change(htb(LEAF, {rate = RATE // 2, quantum = 2000}))
leaf = find(LEAF)
tc.holds(leaf, {parent = TOP})
tc.holds(leaf.options, {rate = RATE // 2, ceil = RATE // 2, buffer = 0, cbuffer = 0, quantum = 2000, prio = 0})
lib.raises("ENOENT", class.change, class, htb(NONE, {rate = RATE}))
print("netlink class: changed")

qdisc:add{ifindex = shaped, handle = FIFO, parent = LEAF, kind = "pfifo", options = pack("=I4", 10)}
tc.holds(tc.find(qdisc:list(), shaped, FIFO), {parent = LEAF, kind = "pfifo"})
lib.raises("EINVAL", class.add, class, {ifindex = shaped, handle = FIFO | 1, kind = "pfifo", options = ""})
qdisc:del{ifindex = shaped, parent = LEAF}
assert(tc.find(qdisc:list(), shaped, FIFO) == nil, "pfifo still listed after del")
print("netlink class: discipline under a class")

lib.raises("EBUSY", class.del, class, {ifindex = shaped, handle = TOP})
class:del{ifindex = shaped, handle = LEAF}
assert(find(LEAF) == nil and find(TOP), "del should remove 1:10 alone")
class:del{ifindex = shaped, handle = TOP}
assert(#class:list{ifindex = shaped} == 0, "no class should be left")
lib.raises("ENOENT", class.del, class, {ifindex = shaped, handle = TOP})
print("netlink class: deleted")

assert(#class:list{ifindex = ABSENT} == 0, "an ifindex no device has should list nothing")
lib.raises("bad argument", class.list, class)
print("netlink class: list by ifindex")

if pids.fq_codel then
	qdisc:add{ifindex = plain, handle = CODEL, kind = "fq_codel"}
	lib.raises("EOPNOTSUPP", class.add, class, {ifindex = plain, handle = CODEL | 1, kind = "fq_codel", options = ""})
	qdisc:del{ifindex = plain}
	print("netlink class: a discipline that makes its own")
end

class:add(htb(LEAF, {rate = RATE, ceil = 2 * RATE, buffer = 25000, prio = 3})) -- left for the test to read with tc

if pids.drr then
	local deficit = {ifindex = shaped, handle = DEFICIT, kind = "drr", options = ""}

	qdisc:add{ifindex = shaped, handle = DRR, parent = LEAF, kind = "drr"}
	class:add(deficit)
	-- the one attribute drr lists is its quantum, a u32
	local header, quantum = unpack("=c4I4", find(DEFICIT).options)
	deficit.options = header .. pack("=I4", 2 * quantum)
	class:change(deficit)
	tc.holds(find(DEFICIT), {parent = ROOT, kind = "drr", options = deficit.options})
	tc.holds(find(LEAF), {parent = ROOT, kind = "htb"})
	print("netlink class: string options")
end

