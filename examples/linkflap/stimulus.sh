#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by tools/examples-run.sh: flaps a dummy interface under the subscriber.

sudo ip link add dummy0 type dummy
dir=$(mktemp -d)
cleanup() {
	sudo pkill -x linkflap-sub
	sudo ip link del dummy0
	rm -r "$dir"
}
cc -O2 examples/linkflap/subscriber.c -o "$dir/linkflap-sub"

load examples/linkflap/watch --context=softirq
group=$(genl ctrl get name linkflap | grep -oiE 'ID-0x[0-9a-f]+' | sed 's/^ID-//i')
sudo "$dir/linkflap-sub" "$group" > "$dir/events" 2>&1 &
sleep 1 # it says nothing once it has joined the group

for _ in 1 2 3; do
	sudo ip link set dummy0 up
	sudo ip link set dummy0 down
done
awaited grep -q "^linkflap: dummy0 flapping (5 transitions)" "$dir/events" || fail "the subscriber printed no event"

echo "the subscriber printed dummy0 flapping (5 transitions)"

