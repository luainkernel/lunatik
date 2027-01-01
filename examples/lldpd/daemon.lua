--
-- SPDX-FileCopyrightText: (c) 2025-2026 Ashwani Kumar Kamal <ashwanikamal.im421@gmail.com>
-- SPDX-License-Identifier: MIT OR GPL-2.0-only
--

-- Daemon to send LLDP frames on given interface, receive them, and remember neighbors.
local raw    = require("socket.raw")
local linux  = require("linux")
local clock  = require("linux.clock")
local thread = require("thread")
local eth    = require("linux.eth").proto
local socket = require("linux.socket")
local rcu    = require("rcu")
local struct = require("struct")
local env    = require("lunatik")._ENV

local shouldstop = thread.shouldstop
local timeval    = struct(socket.layout.timeval)

-- LLDP multicast destination
local ETH_DST_MAC = string.char(0x01,0x80,0xc2,0x00,0x00,0x0e)
-- System Capabilities: station only
local LLDP_CAP_STATION_ONLY = 0x0080
local RX_LEN <const> = 2048
local RCVTIMEO_SEC <const> = 1
local CHASSIS_MAC <const> = 4
local PORT_MAC <const> = 3
local KEY_MAX <const> = 255 -- the longest key an rcu.table takes
local NEIGHBORS_MAX <const> = 32 -- lldpd's own default

local types = {
	end_pdu = 0,
	chassis_id = 1,
	port_id = 2,
	ttl = 3,
	port_desc = 4,
	system_name = 5,
	system_desc = 6,
	capabilities = 7,
}

local config = {
	interface = "veth0",
	port_description = "ethernet interface",
	-- default transmission interval used in lldpd implementation (30s)
	-- https://lldpd.github.io/usage.html
	tx_interval_ms = 30000,
	system = {
		name = "lunatik-lldpd",
		description = "LLDP daemon implemented in Lunatik",
		ttl = 120,
		capabilities = LLDP_CAP_STATION_ONLY,
		capabilities_enabled = LLDP_CAP_STATION_ONLY,
	},
}

local ethertype = string.pack(">I2", eth.LLDP)

local function tlv(t, payload, subtype)
	if subtype then
		payload = string.char(subtype) .. payload
	end
	return string.pack(">I2", (t << 9) | #payload) .. payload
end

local function build_lldp_frame(chassis_id)
	local port_id = config.interface
	local ttl = string.pack(">I2", config.system.ttl)
	local capabilities = string.pack(">I2I2", config.system.capabilities, config.system.capabilities_enabled)

	local pdu = {
		-- Ethernet header
		ETH_DST_MAC,
		chassis_id,
		ethertype,
		-- LLDP TLVs
		tlv(types.chassis_id, chassis_id, CHASSIS_MAC),
		tlv(types.port_id, port_id, 5),
		tlv(types.ttl, ttl),
		tlv(types.port_desc, config.port_description),
		tlv(types.system_name, config.system.name),
		tlv(types.system_desc, config.system.description),
		tlv(types.capabilities, capabilities),
		-- End of LLDPDU
		tlv(types.end_pdu, ""),
	}

	return table.concat(pdu)
end

local function macaddr(addr)
	if #addr ~= 6 then
		return
	end
	return string.format("%02x:%02x:%02x:%02x:%02x:%02x", addr:byte(1, 6))
end

local function escape(char)
	return string.format("\\x%02x", char:byte())
end

-- a peer sends any byte in an ID or a name, and a NUL ends the line print writes
local function printable(text)
	return (text:gsub("[^\x20-\x7e]", escape))
end

local function identifier(payload, mac_subtype)
	if #payload < 2 then
		return
	end
	local subtype = payload:byte(1)
	local value = payload:sub(2)
	if subtype == mac_subtype then
		return macaddr(value)
	end
	return printable(value)
end

local function next_tlv(pdu, offset)
	if offset + 1 > #pdu then
		return
	end
	local header = string.unpack(">I2", pdu, offset)
	local last = offset + 1 + (header & 0x1ff)
	if last > #pdu then
		return
	end
	return header >> 9, pdu:sub(offset + 2, last), last + 1
end

local function chassis_id(nbr, payload)
	nbr.chassis = identifier(payload, CHASSIS_MAC)
end

local function port_id(nbr, payload)
	nbr.port = identifier(payload, PORT_MAC)
end

local function ttl(nbr, payload)
	if #payload == 2 then
		nbr.ttl = string.unpack(">I2", payload)
	end
end

local function system_name(nbr, payload)
	nbr.name = printable(payload)
end

local decode = {
	[types.chassis_id] = chassis_id,
	[types.port_id] = port_id,
	[types.ttl] = ttl,
	[types.system_name] = system_name,
}

local function parse_pdu(pdu)
	local nbr = {name = ""}
	local kind, payload, offset = next_tlv(pdu, 1)
	while kind and kind ~= types.end_pdu do
		local take = decode[kind]
		if take then
			take(nbr, payload)
		end
		kind, payload, offset = next_tlv(pdu, offset)
	end
	return kind and nbr -- no kind: a TLV runs past the PDU, or no end TLV closes it
end

local function iscomplete(nbr)
	return nbr.chassis and nbr.port and nbr.ttl
end

local function parse_lldp(frame)
	if #frame < 14 or string.unpack(">I2", frame, 13) ~= eth.LLDP then
		return
	end

	local nbr = parse_pdu(frame:sub(15))
	if nbr and iscomplete(nbr) then
		nbr.src = frame:sub(7, 12)
		return nbr
	end
end

local function drop_neighbor(seen, published, key, nbr)
	seen[key] = nil
	published[key] = nil
	print(string.format("[lldpd] neighbor dropped port=%s name=%s", nbr.port, nbr.name))
end

local function isfull(seen)
	local count = 0
	for _ in pairs(seen) do
		count = count + 1
	end
	return count >= NEIGHBORS_MAX
end

local function remember_neighbor(seen, published, nbr, now)
	local key = nbr.chassis .. "@" .. nbr.port
	if #key > KEY_MAX then
		return
	end

	local known = seen[key]
	if nbr.ttl == 0 then
		if known then
			drop_neighbor(seen, published, key, known)
		end
		return
	end

	if not known then
		if isfull(seen) then
			return
		end
		print(string.format("[lldpd] neighbor appears port=%s name=%s", nbr.port, nbr.name))
	elseif known.name ~= nbr.name or known.ttl ~= nbr.ttl then
		print(string.format("[lldpd] neighbor changes port=%s name=%s", nbr.port, nbr.name))
	end
	nbr.last_seen = now
	seen[key] = nbr
	published[key] = nbr.ttl
end

local function expire_neighbors(seen, published, now)
	for key, nbr in pairs(seen) do
		local remaining = nbr.ttl - (now - nbr.last_seen) // 1000000000
		if remaining <= 0 then
			drop_neighbor(seen, published, key, nbr)
		else
			published[key] = remaining
		end
	end
end

local ifindex = assert(linux.ifindex(config.interface), config.interface .. ": device not found")
local src_mac = linux.hwaddr(ifindex)
local lldp_frame = build_lldp_frame(src_mac)
local tx_interval_ns = config.tx_interval_ms * 1000000

local function serve(sock, published)
	local seen = {}
	local last_tx = 0

	while (not shouldstop()) do
		local frame = sock:receive(RX_LEN) -- nil when the timeout ends the wait
		local nbr = frame and parse_lldp(frame)
		local now = linux.time(clock.BOOTTIME)
		if nbr and nbr.src ~= src_mac then
			remember_neighbor(seen, published, nbr, now)
		end
		expire_neighbors(seen, published, now)

		if last_tx == 0 or (now - last_tx) >= tx_interval_ns then
			sock:send(lldp_frame)
			print(string.format("[lldpd] frame sent on ifindex=%d (%d bytes)", ifindex, #lldp_frame))
			last_tx = now
		end
	end
end

local function worker()
	local sock <close> = raw.new(eth.LLDP, ifindex)
	sock:setsockopt(socket.sol.SOCKET, socket.so.RCVTIMEO_NEW, timeval:pack(RCVTIMEO_SEC, 0))

	local published = rcu.table()
	env.lldpd = published
	local ok, err = pcall(serve, sock, published)
	env.lldpd = nil

	if not ok and not shouldstop() then -- a stop raises EINTR in the receive it interrupts
		error(err, 0)
	end
	print("[lldpd] worker stopped")
end

return worker

