--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the linux.constants test (see run.sh).
--

local linux     = require("linux")
local bpf       = require("linux.bpf")
local btf       = require("linux.btf")
local errno     = require("linux.errno")
local eth       = require("linux.eth")
local limits    = require("linux.limits")
local nf        = require("linux.nf")
local rtnetlink = require("linux.rtnetlink")
local syscall   = require("linux.syscall")
local tc        = require("linux.tc")
local tls       = require("linux.tls")
local test      = require("tests.lib").test
local check     = require("tests.linux.check")

local INT_MIN <const> = -0x80000000
local INT_MAX <const> = 0x7FFFFFFF
local S16_MIN <const> = -0x8000
local S16_MAX <const> = 0x7FFF
local U32_MAX <const> = 0xFFFFFFFF

-- asm-generic/unistd.h defines each as the name of its __NR3264_ number
local aliases = { "fcntl", "statfs", "fstatfs", "truncate", "ftruncate", "lseek", "sendfile", "newfstatat", "fstat",
	"mmap", "fadvise64" }

local kinds = { "INT", "PTR", "ARRAY", "STRUCT", "UNION", "ENUM", "TYPEDEF", "VOLATILE", "CONST", "RESTRICT",
	"FUNC", "FUNC_PROTO", "VAR", "DATASEC", "DECL_TAG", "TYPE_TAG", "ENUM64" }

test("an unsigned 32-bit constant past INT_MAX keeps its unsigned value", function()
	check.carries("tc.h", tc.h, { ROOT = 0xFFFFFFFF, INGRESS = 0xFFFFFFF1, MAJ_MASK = 0xFFFF0000 })
	check.carries("rtnetlink.table", rtnetlink.table, { MAX = 0xFFFFFFFF })
end)

test("a signed constant below zero keeps its sign", function()
	check.carries("tc.action", tc.action, { UNSPEC = -1 })
	check.carries("nf.ip.pri", nf.ip.pri, { FIRST = INT_MIN, RAW = -300 })
	check.carries("nf.br.pri", nf.br.pri, { FIRST = INT_MIN })
end)

test("a constant within INT_MAX keeps its value", function()
	check.carries("tc.h", tc.h, { MIN_MASK = 0xFFFF })
	check.carries("rtnetlink.table", rtnetlink.table, { MAIN = 254 })
	check.carries("nf.ip.pri", nf.ip.pri, { LAST = INT_MAX })
end)

test("a constant defined as the name of an integer define is carried", function()
	for _, name in ipairs(aliases) do
		assert(syscall.numbers[name] ~= nil, string.format("linux.syscall.numbers.%s is missing", name))
	end
end)

test("a constant defined as a cast is carried where its spec lists it", function()
	check.carries("limits.int", limits.int, { MAX = INT_MAX })
	check.carries("limits.s16", limits.s16, { MIN = S16_MIN, MAX = S16_MAX })
	check.carries("limits.u32", limits.u32, { MAX = U32_MAX })
end)

test("linux.errno holds each errno positive, keyed by the name linux.errname gives it", function()
	check.carries("errno", errno, { EPERM = 1, ENOENT = 2, EAGAIN = 11, ENOMEM = 12, EACCES = 13, EINVAL = 22 })
	for key, value in pairs(errno) do
		local name = linux.errname(value)
		assert(value > 0 and errno[name] == value, string.format("linux.errno.%s: %d is %s", key, value, name))
	end
end)

test("linux.eth carries the Ethernet lengths beside its proto table, and no protocol ID", function()
	check.carries("eth", eth, { HLEN = 14, ALEN = 6 })
	check.carries("eth.proto", eth.proto, { IP = 0x0800 })
	assert(eth.P_IP == nil, "linux.eth.P_IP: " .. tostring(eth.P_IP))
end)

test("linux.tls.record carries the TLS record types", function()
	check.carries("tls.record", tls.record, { HANDSHAKE = 22 })
end)

test("linux.bpf carries the map and clock helpers, the argument limit and the name length", function()
	check.carries("bpf.func", bpf.func, { map_lookup_elem = 1, map_update_elem = 2, map_delete_elem = 3,
		ktime_get_ns = 5 })
	check.carries("bpf.max", bpf.max, { FUNC_REG_ARGS = 5 })
	check.carries("bpf.obj", bpf.obj, { NAME_LEN = 16 })
	check.holds("bpf.obj", bpf.obj, { "NAME_LEN" })
end)

test("linux.btf carries the names its specs list and no other", function()
	check.carries("btf", btf, { MAGIC = 0xEB9F, VERSION = 1 })
	check.carries("btf.kind", btf.kind, { INT = 1, ENUM64 = 19 })
	check.carries("btf.int", btf.int, { SIGNED = 1 })
	check.carries("btf.var", btf.var, { GLOBAL_ALLOCATED = 1 })
	check.carries("btf.func", btf.func, { STATIC = 0, GLOBAL = 1, EXTERN = 2 })
	check.holds("btf", btf, { "MAGIC", "VERSION", "kind", "int", "var", "func" })
	check.holds("btf.kind", btf.kind, kinds)
	check.holds("btf.int", btf.int, { "SIGNED" })
	check.holds("btf.var", btf.var, { "GLOBAL_ALLOCATED" })
	check.holds("btf.func", btf.func, { "STATIC", "GLOBAL", "EXTERN" })
end)

