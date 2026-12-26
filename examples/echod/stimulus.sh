#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by tools/examples-run.sh: sends a line and reads it back.

load examples/echod/daemon spawn

reply=$(timeout 3 nc 127.0.0.1 1337 <<< "hello kernel!" || true) # nc may wait for the server past its input
[ "$reply" = "hello kernel!" ] || fail "127.0.0.1:1337 sent back '$reply'"

echo "a line sent to 127.0.0.1:1337 came back"

