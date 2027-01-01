--
-- SPDX-FileCopyrightText: (c) 2025-2027 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--

---
-- UNIX domain socket (AF_UNIX) operations.
-- This module provides an OOP-style abstraction over the `socket` module for
-- AF_UNIX sockets, modeled after `socket.inet`.
--
-- A socket instance can be created with an optional path stored as default
-- address, which is then reused automatically in `bind`, `connect`, and
-- `dgram:sendto` without an explicit per-call address.
--
-- @module socket.unix
-- @see socket
-- @see socket.inet
--
local socket = require("socket")
local class  = require("crater.class")

local sk   = require("linux.socket")
local af   = sk.af
local sock = sk.sock

---
-- Base class for UNIX domain socket objects.
-- @type unix

---
-- Derives a specialization of the class, as `unix.stream` and `unix.dgram` are, or wraps a table
-- in it. It opens no socket: calling the class does, `unix.stream(path)`.
-- @function unix:new
-- @tparam[opt] table o an initial object table.
-- @treturn unix the derived class or the wrapped table.
-- @see crater.class
local unix = class{}

---
-- Creates a new UNIX domain socket instance.
-- This is the primary way to create instances (e.g. `local s = unix.stream(path)`).
-- @param path (string) [optional] Default UNIX socket path stored in the object.
--   Reused by `bind`, `connect` and `dgram:sendto` when no explicit path is given.
-- @return (table) A new unix socket object.
-- @see socket.new
function unix:__call(path)
	local o = self:new{path = path}
	o.socket = socket.new(af.UNIX, self.type, 0)
	return o
end

---
-- Closes the underlying socket.
-- @see socket.close
function unix:close()
	self.socket:close()
end

---
-- Binds the socket to a UNIX domain path.
-- @param path (string) [optional] Path to bind to.
--   Defaults to the path provided at construction time.
-- @see socket.bind
function unix:bind(path)
	self.socket:bind(path or self.path)
end

---
-- Connects the socket to a UNIX domain path.
-- @param path (string) [optional] Path to connect to.
--   Defaults to the path provided at construction time.
-- @return (boolean) `true` once connected, or `false` when a send timeout ended the wait for room in the
--   listener's backlog.
-- @see socket.connect
function unix:connect(path)
	return self.socket:connect(path or self.path)
end

---
-- Sends data through the socket.
-- For connected STREAM sockets, `path` is omitted. For DGRAM sockets,
-- use `sendto()` to send to the stored path or an explicit destination.
-- @param msg (string) The message to send.
-- @param path (string) [optional] Explicit destination socket path.
-- @return (number|boolean) Number of bytes sent, or `false` when a send timeout ended the wait with
--   nothing queued.
-- @raise error on failure.
-- @see socket.send
function unix:send(msg, path)
	if path then
		return self.socket:send(msg, path)
	end
	return self.socket:send(msg)
end

---
-- Receives data from the socket.
-- @param ... Varargs passed directly to `socket:receive()`.
-- @return Varargs returned by `socket:receive()`.
-- @see socket.receive
function unix:receive(...)
	return self.socket:receive(...)
end

---
-- Gets the local address (path) of the socket.
-- @return (string) The local path, carrying its leading NUL when the name is an abstract one, and the
--   empty string when the socket is unbound.
-- @see socket.getsockname
function unix:getsockname()
	return self.socket:getsockname()
end

---
-- Gets the remote address (path) the socket is connected to.
-- @return (string) The remote path, carrying its leading NUL when the name is an abstract one, and the
--   empty string when the peer is unbound.
-- @see socket.getpeername
function unix:getpeername()
	return self.socket:getpeername()
end

---
-- STREAM socket specialization (connection-oriented).
-- Create instances with `unix.stream([path])`.
-- @table unix.stream
-- @field type The socket type (`linux.socket.sock.STREAM`).
unix.stream = unix:new{type = sock.STREAM}

---
-- Listens for incoming connections on a STREAM socket.
-- @param backlog (number) Maximum length of the queue of pending connections.
-- @see socket.listen
function unix.stream:listen(backlog)
	self.socket:listen(backlog)
end

---
-- Accepts an incoming connection on a listening STREAM socket.
-- @param flags (number) [optional] Flags for the accept operation.
-- @return A new socket object for the accepted connection, or `nil` and `"EAGAIN"` when the wait
--   ended with no connection to accept.
-- @see socket.accept
function unix.stream:accept(flags)
	return self.socket:accept(flags)
end

---
-- DGRAM socket specialization (connectionless).
-- Create instances with `unix.dgram([path])`.
-- The optional path is stored as the default destination for `sendto`.
-- @table unix.dgram
-- @field type The socket type (`linux.socket.sock.DGRAM`).
unix.dgram = unix:new{type = sock.DGRAM}

---
-- Receives data from a DGRAM socket along with the sender's path.
-- @param len (number) Maximum number of bytes to receive.
-- @param flags (number) [optional] Receive flags.
-- @return (string) The received data, or `nil` when the wait ended with nothing to read.
-- @return (string) The sender's path, carrying its leading NUL when the name is an abstract one;
--   nothing follows the message when the peer never bound, and `"EAGAIN"` follows that `nil`.
-- @see socket.receivefrom
function unix.dgram:receivefrom(len, flags)
	return self.socket:receivefrom(len, flags)
end

---
-- Sends data to a UNIX domain socket path.
-- If `path` is omitted, uses the path provided at construction time.
-- @param msg (string) The message to send.
-- @param path (string) [optional] Destination socket path.
-- @return (number|boolean) Number of bytes sent, or `false` when a send timeout ended the wait with
--   nothing queued.
-- @raise error on failure.
-- @see unix.send
function unix.dgram:sendto(msg, path)
	return self:send(msg, path or self.path)
end

return unix

