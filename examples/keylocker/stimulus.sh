#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by tools/examples-run.sh: loads the notifier, which only a local keyboard drives.

load examples/keylocker/notifier --context=hardirq
fail "needs the keys of a local keyboard (#1802)"

