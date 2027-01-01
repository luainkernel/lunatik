#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Runs all probe regression tests.
#
# Usage: sudo bash tests/probe/run.sh

DIR="$(dirname "$(readlink -f "$0")")"
FAILED=0

SEP=$'\n'
for t in "$DIR"/kprobe_concurrent.sh "$DIR"/armed.sh "$DIR"/percpu_probe.sh "$DIR"/argument.sh \
	"$DIR"/dropreason.sh "$DIR"/handlers.sh "$DIR"/aggregate.sh "$DIR"/raise.sh \
	"$DIR"/nested.sh; do
	echo "${SEP}# --- $(basename "$t") ---"
	bash "$t" || FAILED=$((FAILED+1))
done

exit $FAILED

