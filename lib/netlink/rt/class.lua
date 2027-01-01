--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--

---
-- Traffic class interface. A `netlink.session` specialization over the
-- `NETLINK_ROUTE` protocol: create an instance with `netlink.rt.class()`, then
-- add, change, delete and list the classes of a device's queueing disciplines;
-- the underlying socket is closed by `close()` (or the to-be-closed
-- `__close`). All methods block and require a sleepable runtime.
--
-- A `handle` and a `parent` are integers, as `netlink.rt.qdisc` takes them. A
-- class's handle has the major of its discipline's.
--
-- The `options` of an `htb` class are a table, where a field left out is zero:
--
-- * `rate`, what the class is guaranteed, and `ceil`, the most it takes while
--   its parent has rate to spare (default `rate`), in bytes per second;
-- * `buffer` and `cbuffer`, the burst at `rate` and at `ceil`, in ticks of 64 ns
--   at that rate, 15625 being 1 ms; with none the class waits for a timer
--   before each packet, and sends less than its rate;
-- * `quantum`, the bytes the class sends in its turn, taken from `rate` and the
--   discipline's `rate2quantum` when it is zero;
-- * `prio`, from 0, the first served, to 7;
-- * `level`, 0 for a class with no class under it, which only `list` returns.
--
-- Those of any other kind are a string, the payload of `TCA_OPTIONS`.
--
-- @module netlink.rt.class
-- @see netlink.session
-- @see netlink.rt.qdisc
--

local tc      = require("netlink.rt.tc")
local message = require("netlink.message")
local struct  = require("crater.struct")

local limits = require("linux.limits")
local rtnl   = require("linux.rtnetlink")
local sched  = require("linux.tc")

local pack, unpack = string.pack, string.unpack
local min = math.min

local htb = sched.htb

local tc_htb_opt = struct(sched.layout.tc_htb_opt)

local U64 <const> = "=I8"
local U32_MAX <const> = limits.u32.MAX

-- a rate the u32 of tc_ratespec cannot hold goes in an attribute of its own
local function rate64(rate)
	return rate > U32_MAX and pack(U64, rate) or nil
end

local disciplines = {htb = {}}

function disciplines.htb.encode(options)
	local rate = options.rate or 0
	local ceil = options.ceil or rate
	return message.attrs{
		[htb.attr.PARMS]  = tc_htb_opt:pack(min(rate, U32_MAX), min(ceil, U32_MAX), options.buffer or 0,
			options.cbuffer or 0, options.quantum or 0, 0, options.prio or 0),
		[htb.attr.RATE64] = rate64(rate),
		[htb.attr.CEIL64] = rate64(ceil),
	}
end

function disciplines.htb.decode(attrs)
	local rate, ceil, buffer, cbuffer, quantum, level, prio = tc_htb_opt:unpack(attrs[htb.attr.PARMS])
	local wide, wideceil = attrs[htb.attr.RATE64], attrs[htb.attr.CEIL64]
	return {
		rate = wide and unpack(U64, wide) or rate, ceil = wideceil and unpack(U64, wideceil) or ceil,
		buffer = buffer, cbuffer = cbuffer, quantum = quantum, level = level, prio = prio,
	}
end

---
-- @type class

---
-- Wraps a table in the class, or derives a class from it. It opens no socket: calling the class
-- does, `netlink.rt.class()`.
-- @function class:new
-- @tparam[opt] table o an initial object table.
-- @treturn class the wrapped table or the derived class.
-- @see crater.class
local class = tc:new{
	GET = rtnl.rtm.GETTCLASS, NEW = rtnl.rtm.NEWTCLASS, DEL = rtnl.rtm.DELTCLASS,
	disciplines = disciplines,
}

---
-- Opens a session, calling the class: `netlink.rt.class([pid])`.
-- @function class:__call
-- @tparam[opt] integer pid a task whose network namespace the session talks to, as `socket.new`
--   takes it; the initial network namespace when absent.
-- @treturn class a new class object; `nil` and `"ESRCH"` if no task has that pid, or the task
--   has exited.
-- @raise `EOPNOTSUPP` on a kernel whose sockets cannot hold a namespace of their own.
-- @see netlink.session

---
-- Lists the classes of every queueing discipline of a device.
-- @function class:list
-- @tparam table opts list options: `ifindex`.
-- @treturn table list of class tables, each with `ifindex`, `handle`, `parent`, `linux.tc.h.ROOT` for
--   a class at the top of its discipline, `kind`, that of the discipline, and `options`, a table or
--   a string as `add` takes them, nil for a kind that reports none; empty when no device has that
--   `ifindex`.

---
-- Adds a class to a queueing discipline.
-- @function class:add
-- @tparam table opts class parameters: `ifindex`, `handle`, `kind`, that of the discipline,
--   `options`, and optional `parent`, the handle of the class above (default the top of the
--   discipline).
-- @raise the name of the errno a netlink error reply carries: `EEXIST` when the class exists,
--   `ENOENT` when the device has no discipline of that major, `EINVAL` when the `rate` of an `htb`
--   class is zero or left out, `EOPNOTSUPP` under a discipline that makes its own classes; "the
--   options of kind ... are a string", for a table given to a kind that takes none.

---
-- Changes the options of a class, found by its handle.
-- @function class:change
-- @tparam table opts class parameters: `ifindex`, `handle`, `kind` and `options`, as `add` takes
--   them: the whole set, a field left out being zero and not what it was.
-- @raise the name of the errno a netlink error reply carries: `ENOENT` when no class has that
--   `handle`, `EINVAL` for a `rate` as `add` does; "the options of kind ... are a string", as `add` does.

---
-- Deletes a class.
-- @tparam table opts class parameters: `ifindex` and `handle`.
-- @raise the name of the errno a netlink error reply carries: `EBUSY` while the class has classes
--   under it, `ENOENT` when no class has that `handle`.
function class:del(opts)
	self:send(self.DEL, opts, opts.handle, sched.h.UNSPEC)
end

return class

