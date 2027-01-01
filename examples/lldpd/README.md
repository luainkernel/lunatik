# lldpd

[lldpd](daemon.lua) sends and receives LLDP on one AF_PACKET socket. It remembers each neighbor by
`chassis@port` until the TTL its last frame carried elapses, or a frame with TTL 0 arrives, and logs a
neighbor that appears, changes or goes. While it runs, `lunatik._ENV.lldpd` is an `rcu.table` of the
seconds each neighbor has left, which [neighbors](neighbors.lua) reads from the REPL. It keeps up to 32
neighbors, and leaves out one whose `chassis@port` is longer than 255 bytes, the longest key an
`rcu.table` takes. A byte of an ID or a name that is not printable ASCII shows as `\xNN`.

The interface is `config.interface` in [daemon.lua](daemon.lua), `veth0` by default, and a frame goes out
every 30 seconds (`tx_interval_ms`).

## Usage

```
sudo make install                          # installs Lunatik and the examples

# the LLDP daemon sends and receives on a single Ethernet interface
# you may use an existing interface, or create a virtual one for testing

# create a veth pair (the example uses veth0 by default)
sudo ip link add veth0 type veth peer name veth1
sudo ip link set veth0 up
sudo ip link set veth1 up

sudo lunatik spawn examples/lldpd/daemon    # runs lldpd

# verify LLDP frames are being transmitted
sudo tcpdump -i veth0 -e ether proto 0x88cc -vv

# be a neighbor: from the other end, send a frame of chassis 02:00:00:00:00:01, port eth0, TTL 120, name peer
printf '\x01\x80\xc2\x00\x00\x0e\x02\x00\x00\x00\x00\x01\x88\xcc\x02\x07\x04\x02\x00\x00\x00\x00\x01\x04\x05\x05eth0\x06\x02\x00\x78\x0a\x04peer\x00\x00' |
	sudo socat -u - INTERFACE:veth1

# read the seconds each neighbor has left, all of them or one
sudo lunatik                               # opens the kernel REPL
> neighbors = require("examples.lldpd.neighbors")
> neighbors.list()
02:00:00:00:00:01@eth0  113
> neighbors["02:00:00:00:00:01@eth0"]
113

sudo lunatik stop examples/lldpd/daemon     # stops lldpd
sudo ip link del veth0
```

