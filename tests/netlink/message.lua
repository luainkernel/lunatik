--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the netlink message test (see message.sh).

local message = require("netlink.message")
local test    = require("tests.lib").test

-- arbitrary header and attribute-type tokens for the pure round-trip
local MTYPE, FLAGS, SEQ = 16, 5, 1
local U32ATTR, STRATTR  = 4, 3

local payload = message.attrs{[U32ATTR] = 0x01020304, [STRATTR] = "eth0\0"}
local buf = message.encode(MTYPE, FLAGS, SEQ, payload)

local msgs = message.parse(buf)
assert(#msgs == 1 and msgs[1].type == MTYPE and msgs[1].flags == FLAGS, "message header round-trip failed")

local attrs = message.parseattrs(msgs[1].body, 1)
assert(string.unpack("=I4", attrs[U32ATTR]) == 0x01020304, "u32 attribute round-trip failed")
assert(string.unpack("z", attrs[STRATTR]) == "eth0", "string attribute round-trip failed")
print("netlink message: round-trip ok")

-- malformed wire data stops cleanly (never raises); invalid input raises
assert(#message.parse("") == 0 and #message.parse(buf:sub(1, #buf - 2)) == 0,
	"truncated buffer should parse to no messages")
assert(message.attrs{} == "" and next(message.parseattrs("", 1)) == nil, "empty attribute set should round-trip empty")
assert(not pcall(message.attrs, {[U32ATTR] = -1}), "non-u32 number should raise")
print("netlink message: edge cases ok")

assert(message.parseattrs(payload)[U32ATTR] == attrs[U32ATTR], "an omitted position should parse from the first byte")
print("netlink message: default position ok")

local PREFIX <const> = "family header..." -- 16 bytes, so an attribute after it is aligned
local SHORT <const>  = 2 -- below either header, and nonzero so a parse with no guard still advances

local whole = message.attrs{[U32ATTR] = 0x01020304}
local last  = message.attrs{[STRATTR] = "eth0"} -- its first two bytes are its nla_len, its first four its header

local malformed = {
	["a body cut inside an attribute's header"]      = last:sub(1, 2),
	["a body cut inside an attribute's payload"]     = last:sub(1, 6),
	["an nla_len shorter than the attribute header"] = string.pack("=I2", SHORT) .. last:sub(3),
	["an nla_len past the end of the body"]          = string.pack("=I2", #last + 1) .. last:sub(3),
}

local function checkwhole(body, pos)
	local parsed = message.parseattrs(body, pos)
	assert(parsed[U32ATTR] == attrs[U32ATTR], "the attribute before the malformed one is missing from position " .. pos)
	parsed[U32ATTR] = nil
	assert(next(parsed) == nil, "the malformed attribute was parsed from position " .. pos)
end

for name, tail in pairs(malformed) do
	test(name, function()
		checkwhole(whole .. tail, 1)
		checkwhole(PREFIX .. whole .. tail, #PREFIX + 1)
	end)
end

test("an nlmsg_len shorter than the message header", function()
	local parsed = message.parse(buf .. string.pack("=I4", SHORT) .. buf:sub(5))
	assert(parsed[1] and parsed[1].body == payload, "the message before the malformed one is missing")
	assert(#parsed == 1, "the malformed message was parsed")
end)

