#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Runs all socket tests and reports aggregated KTAP results.
#
# Usage: sudo bash tests/socket/run.sh

DIR="$(dirname "$(readlink -f "$0")")"
FAILED=0

SEP=""
for t in "$DIR"/setsockopt.sh "$DIR"/again.sh "$DIR"/sctp.sh "$DIR"/smc.sh "$DIR"/packet.sh "$DIR"/raw.sh "$DIR"/address.sh "$DIR"/bounds.sh "$DIR"/inet.sh "$DIR"/connect.sh "$DIR"/stop.sh "$DIR"/inprogress.sh "$DIR"/orphan.sh "$DIR"/unix/run.sh; do
	name="${t#"$DIR"/}"; name="${name%/run.sh}"; name="${name%.sh}"
	echo "${SEP}# --- $name ---"
	SEP=$'\n'
	bash "$t" || FAILED=$((FAILED+1))
done

exit $FAILED

