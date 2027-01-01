#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Runs all thread tests and reports aggregated KTAP results.
#
# Usage: sudo bash tests/thread/run.sh

DIR="$(dirname "$(readlink -f "$0")")"
FAILED=0

SEP=""
for t in "$DIR"/shouldstop.sh "$DIR"/run_during_load.sh "$DIR"/foreign_object.sh "$DIR"/run_args.sh "$DIR"/task.sh "$DIR"/name.sh "$DIR"/self_stop.sh "$DIR"/release.sh "$DIR"/module.sh "$DIR"/stop.sh "$DIR"/keep.sh "$DIR"/order.sh "$DIR"/atomic.sh "$DIR"/died.sh "$DIR"/path.sh; do
	echo "${SEP}# --- $(basename "$t") ---"
	SEP=$'\n'
	bash "$t" || FAILED=$((FAILED+1))
done

exit $FAILED

