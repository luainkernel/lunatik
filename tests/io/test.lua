--
-- SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--
-- Kernel-side script for the io test (see run.sh).

local linux = require("linux")

local TMPFILE = "/tmp/lunatik_io_test"
local CONTENT = "hello lunatik\n"

-- io.type on non-file values
assert(not io.type("x"),  "io.type(string) should fail")
assert(not io.type(42),   "io.type(number) should fail")
assert(not io.type(nil),  "io.type(nil) should fail")

-- open non-existent file
local f, err = io.open("/nonexistent/lunatik_io_test", "r")
assert(f == nil,            "open non-existent: expected nil")
assert(type(err) == "string", "open non-existent: expected error string")

-- open with unsupported mode raises an error
local ok2 = pcall(io.open, "/proc/version", "x")
assert(not ok2, "open with invalid mode should raise")

-- open /proc/version for reading
local f3 = assert(io.open("/proc/version", "r"))
assert(io.type(f3) == "file", "io.type on open file")

-- read("l"): one line without newline
local line = f3:read("l")
assert(type(line) == "string" and #line > 0, "read('l'): expected non-empty string")
assert(line:sub(-1) ~= "\n",                 "read('l'): must not include newline")

-- read past EOF returns nil
assert(f3:read("l") == nil, "read past EOF returns nil")

-- close and check type
f3:close()
assert(io.type(f3) == "closed file", "io.type after close")

-- read on closed file must raise
local ok, _ = pcall(function() f3:read("l") end)
assert(not ok, "read on closed file must raise")

-- write on closed file must raise
local ok3 = pcall(function() f3:write("x") end)
assert(not ok3, "write on closed file must raise")

-- read("L"): line with newline
local f4 = assert(io.open("/proc/version", "r"))
local lineL = f4:read("L")
assert(type(lineL) == "string", "read('L'): expected string")
assert(lineL:sub(-1) == "\n", "read('L'): must include newline")
f4:close()

-- read("a"): read entire file
local f5 = assert(io.open("/proc/version", "r"))
local all = f5:read("a")
assert(type(all) == "string" and #all > 0, "read('a'): expected non-empty string")
f5:close()

-- io.lines: iterate /proc/version
local nlines = 0
for l in io.lines("/proc/version") do
	assert(type(l) == "string", "io.lines: expected string per line")
	nlines = nlines + 1
end
assert(nlines > 0, "io.lines: expected at least one line")

-- write, read back, append, seek, read by count
local fw = assert(io.open(TMPFILE, "w"))
assert(fw:write(CONTENT),        "write: expected truthy")
assert(fw:flush(),               "flush: expected truthy")
fw:close()

local fr = assert(io.open(TMPFILE, "r"))
local got = fr:read("a")
assert(got == CONTENT, "read-back: got " .. tostring(got))
fr:close()

local fa = assert(io.open(TMPFILE, "a"))
fa:write(CONTENT)
fa:close()

local fr2 = assert(io.open(TMPFILE, "r"))
local got2 = fr2:read("a")
assert(got2 == CONTENT .. CONTENT, "append: got " .. tostring(got2))
fr2:close()

-- seek and read by count
local fs = assert(io.open(TMPFILE, "r"))
local size = fs:seek("end", 0)
assert(size == #CONTENT * 2, "seek('end'): size mismatch")
fs:seek("set", 0)
local chunk = fs:read(5)
assert(chunk == "hello", "read(5): got " .. tostring(chunk))
fs:seek("cur", 0)

-- file:lines iterator
fs:seek("set", 0)
local lcount = 0
for l in fs:lines() do
	assert(type(l) == "string", "file:lines: expected string")
	lcount = lcount + 1
end
assert(lcount == 2, "file:lines: expected 2 lines, got " .. tostring(lcount))
fs:close()

-- open with "r+" (read-write): write then read back
local frw = assert(io.open(TMPFILE, "r+"))
frw:seek("set", 0)
frw:write("HELLO")
frw:seek("set", 0)
local rw = frw:read(5)
assert(rw == "HELLO", "r+: read back got " .. tostring(rw))
frw:close()

-- seek("cur") counts from what the script read and wrote, whatever io has read ahead into its BUFSIZE bytes
local BUFSIZE = 512
local LINE = "0123456789abcdef"
local DATA = LINE:rep(2 * BUFSIZE // #LINE)

local function assertseek(expected, file, ...)
	local position, message = file:seek(...)
	assert(position == expected, "seek: expected " .. expected .. ", got " .. tostring(position or message))
end

local function assertread(expected, file, format)
	local content = file:read(format)
	assert(content == expected, "read: expected " .. expected .. ", got " .. tostring(content))
end

local positioned = assert(io.open(TMPFILE, "w+"))
positioned:write(DATA)
assertseek(#DATA, positioned)
positioned:seek("set")
positioned:read(5)
assertseek(5, positioned)
assertread("56789", positioned, 5)

-- read("n") reads the "a" that ends the number and pushes it back
positioned:seek("set")
assertread(123456789, positioned, "n")
assertseek(10, positioned)
assertread("a", positioned, 1)

-- taking the size and coming back lands where the script was, not where io read ahead
positioned:seek("set", 5)
positioned:read(5)
local current = positioned:seek()
assertseek(#DATA, positioned, "end")
assertseek(current, positioned, "set", current)
assertread("abcdef", positioned, 6)

-- bytes read from the start, then an offset from there: inside the buffer, up to its edge and past it
local moves = {{5, 3}, {5, -5}, {5, BUFSIZE}, {BUFSIZE, 1}, {BUFSIZE, -1}, {BUFSIZE + 5, -BUFSIZE}}
for _, move in ipairs(moves) do
	local count, offset = move[1], move[2]
	local target = count + offset
	positioned:seek("set")
	positioned:read(count)
	assertseek(target, positioned, "cur", offset)
	assertread(DATA:sub(target + 1, target + #LINE), positioned, #LINE)
end
positioned:close()

-- a read, a seek and a write: the bytes land where the read stopped
local updated = assert(io.open(TMPFILE, "r+"))
updated:read(5)
updated:seek("cur")
updated:write("HELLO")
assertseek(10, updated)
updated:seek("set")
assertread("01234HELLOabcdef", updated, #LINE)
updated:close()

-- a read and a write with no seek between them: the bytes land where the read stopped, and the next read follows them
local WORD = "HELLO"
local reads = {{5, 5}, {"n", 10}, {BUFSIZE, BUFSIZE}, {BUFSIZE + 5, BUFSIZE + 5}}
local mixed = assert(io.open(TMPFILE, "r+"))
for _, read in ipairs(reads) do
	local format, position = read[1], read[2]
	local rest = DATA:sub(position + #WORD + 1)
	mixed:seek("set")
	mixed:write(DATA)
	mixed:seek("set")
	mixed:read(format)
	mixed:write("", WORD)
	assertread(rest:sub(1, #LINE), mixed, #LINE)
	assertseek(position + #WORD + #LINE, mixed)
	mixed:seek("set")
	assertread(DATA:sub(1, position) .. WORD .. rest, mixed, "a")
end
mixed:close()

-- a write to a file opened to append moves to the end
local appended = assert(io.open(TMPFILE, "a"))
appended:write(LINE)
assertseek(#DATA + #LINE, appended)
appended:close()

-- after a read too: an empty write moves nothing, and past the bytes written nothing is left to read
local extended = assert(io.open(TMPFILE, "a+"))
extended:read(5)
extended:write("")
assertread("56789", extended, 5)
extended:write(LINE)
assertread("", extended, "a")
assertseek(#DATA + 2 * #LINE, extended)
extended:seek("end", -2 * #LINE)
assertread(LINE .. LINE, extended, "a")
extended:close()

-- a seq_file
local version = assert(io.open("/proc/version"))
version:read(5)
assertseek(5, version)
assertread(all:sub(6), version, "a")
version:close()

-- a seq_file asked for its position keeps its content: the counter, past what io read ahead, is from the first read
local STAT = "/proc/stat"

local function softirqs(file)
	return tonumber(file:read("a"):match("\nsoftirq (%d+)"))
end

local stat = assert(io.open(STAT))
stat:read(5)
assertseek(5, stat)
local later = assert(io.open(STAT))
local latest = softirqs(later)
later:close()
linux.schedule(10) -- the timer that ends it is one more softirq
local counted = softirqs(stat)
assert(counted <= latest, "seek: expected at most " .. latest .. " softirqs, got " .. counted)
stat:close()

-- a sysctl of an integer reads as ended past its first byte: only what was read ahead holds the rest
local SYSCTL = "/proc/sys/kernel/cap_last_cap"
local sysctl = assert(io.open(SYSCTL))
local value = sysctl:read("a")
sysctl:seek("set")
assertread(value:sub(1, 1), sysctl, 1)
assertseek(1, sysctl)
assertread(value:sub(2), sysctl, "a")
sysctl:close()

-- a device that keeps no position answers 0
local random = assert(io.open("/dev/urandom"))
random:read(5)
assertseek(0, random)
random:close()

print("io: all tests passed")

