--
-- SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--

---
-- Queueing discipline interface. A `netlink.session` specialization over the
-- `NETLINK_ROUTE` protocol: create an instance with `netlink.rt.qdisc()`, then
-- add, change, delete and list the queueing disciplines of the devices; the
-- underlying socket is closed by `close()` (or the to-be-closed `__close`).
-- All methods block and require a sleepable runtime.
--
-- A `handle` and a `parent` are the 32-bit integers the kernel keeps, the major
-- in the upper 16 bits and the minor in the lower: `tc`'s `1:` is `0x10000` and
-- its `1:10` is `0x10010`. The root of a device is `linux.tc.h.ROOT`.
--
-- The `options` of `htb` are a table: `defcls`, the minor of the class that
-- takes a packet no class claims, and `rate2quantum`, the divisor of a class's
-- rate that gives a `quantum` left at zero, which the kernel reads as 1 when it
-- is zero itself. Those of any other kind are a string, the payload of
-- `TCA_OPTIONS` as the kernel's `linux/pkt_sched.h` lays it out.
--
-- @module netlink.rt.qdisc
-- @see netlink.session
-- @see netlink.rt.class
-- @usage
-- local rt = require("netlink").rt
-- local qdisc <close> = rt.qdisc()
-- local class <close> = rt.class()
--
-- -- on device 2, 1 MB/s for the class 1:10, which takes every packet no other claims
-- qdisc:add{ifindex = 2, handle = 0x10000, kind = "htb", options = {defcls = 0x10, rate2quantum = 10}}
-- class:add{ifindex = 2, handle = 0x10010, kind = "htb",
-- 	options = {rate = 1000000, buffer = 250000, cbuffer = 250000}}
--

local tc      = require("netlink.rt.tc")
local message = require("netlink.message")
local struct  = require("crater.struct")

local rtnl  = require("linux.rtnetlink")
local sched = require("linux.tc")

local htb, ROOT = sched.htb, sched.h.ROOT

local tc_htb_glob = struct(sched.layout.tc_htb_glob)

local disciplines = {htb = {}}

function disciplines.htb.encode(options)
	return message.attrs{
		[htb.attr.INIT] = tc_htb_glob:pack(htb.PROTOVER, options.rate2quantum or 0, options.defcls or 0, 0, 0),
	}
end

function disciplines.htb.decode(attrs)
	local _, rate2quantum, defcls = tc_htb_glob:unpack(attrs[htb.attr.INIT])
	return {rate2quantum = rate2quantum, defcls = defcls}
end

---
-- @type qdisc

---
-- Wraps a table in the class, or derives a class from it. It opens no socket: calling the class
-- does, `netlink.rt.qdisc()`.
-- @function qdisc:new
-- @tparam[opt] table o an initial object table.
-- @treturn qdisc the wrapped table or the derived class.
-- @see crater.class
local qdisc = tc:new{
	GET = rtnl.rtm.GETQDISC, NEW = rtnl.rtm.NEWQDISC, DEL = rtnl.rtm.DELQDISC,
	disciplines = disciplines,
}

-- the kernel dumps every device's disciplines whatever ifindex the header carries
function qdisc:header()
	return tc.header(self, nil, 0)
end

---
-- Opens a session, calling the class: `netlink.rt.qdisc([pid])`.
-- @function qdisc:__call
-- @tparam[opt] integer pid a task whose network namespace the session talks to, as `socket.new`
--   takes it; the initial network namespace when absent.
-- @treturn qdisc a new qdisc object; `nil` and `"ESRCH"` if no task has that pid, or the task
--   has exited.
-- @raise `EOPNOTSUPP` on a kernel whose sockets cannot hold a namespace of their own.
-- @see netlink.session

---
-- Lists the queueing disciplines of every device.
-- @function qdisc:list
-- @tparam[opt] table opts list options, of which a queueing discipline takes none.
-- @treturn table list of discipline tables, each with `ifindex`, `handle`, `parent`, `kind` and
--   `options`; the `handle` of a device's default discipline is zero, and `options`, a table or a
--   string as `add` takes them, is nil for a kind that reports none.

---
-- Adds a queueing discipline to a device.
-- @function qdisc:add
-- @tparam table opts discipline parameters: `ifindex`, `handle`, whose minor is zero, `kind`, and
--   optional `parent`, the root of the device (default) or the handle of a class, and `options`,
--   without which the kernel refuses some kinds, `htb` among them. Given a `handle` of zero the
--   kernel picks one, and replaces a discipline of another kind instead of raising `EEXIST`.
-- @raise the name of the errno a netlink error reply carries: `EEXIST` when the parent holds a
--   discipline other than the device's default, `ENOENT` when the kernel has no such kind,
--   `ENODEV` when no device has that `ifindex`; "the options of kind ... are a string", for a table
--   given to a kind that takes none.

---
-- Changes the options of a queueing discipline, found by its handle.
-- @function qdisc:change
-- @tparam table opts discipline parameters: `ifindex`, `handle`, `options`, as `add` takes them,
--   and optional `kind`, that of the discipline.
-- @raise the name of the errno a netlink error reply carries: `ENOENT` when no discipline has that
--   `handle`, `EINVAL` when it is of another `kind` or of one whose options cannot change, which
--   `htb` is; "the options of kind ... are a string", as `add` does.

---
-- Deletes a queueing discipline, with its classes, which gives the parent its default one back.
-- @tparam table opts discipline parameters: `ifindex`, and optional `parent`, as `add` takes it, and
--   `handle`, that of the discipline there.
-- @raise the name of the errno a netlink error reply carries: `ENOENT` when the parent holds only the
--   device's default discipline, `EINVAL` when the discipline there has another `handle`.
function qdisc:del(opts)
	self:send(self.DEL, opts, opts.handle or 0, opts.parent or ROOT)
end

return qdisc

