#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by tools/examples-run.sh: loads the driver, which only its mouse drives.

load examples/xiaomi/driver --context=softirq
fail "needs the Xiaomi Silent Mouse"

