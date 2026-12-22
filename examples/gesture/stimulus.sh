#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by tools/examples-run.sh: loads the driver, which only a drag of its tablet drives.

load examples/gesture/driver --context=softirq
fail "needs a drag of the QEMU USB Tablet (#1802)"

