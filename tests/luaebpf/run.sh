#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Runs the cases of `lunatik run --dev`, `lunatik attach`, `lunatik detach`, `lunatik stop` and
# `lunatik unload` and reports aggregated KTAP results. The compiler's cases are luaebpf's own suite,
# which tests/run.sh runs after this one.
#
# Usage: sudo bash tests/luaebpf/run.sh

DIR="$(dirname "$(readlink -f "$0")")"
FAILED=0

SEP=""
CASES="load stop closed unload release undo devices place notarget verifierlog example_filter example_sniclassify"

for t in $CASES; do
	echo "${SEP}# --- $t.sh ---"
	SEP=$'\n'
	bash "$DIR/$t.sh" || FAILED=$((FAILED+1))
done

exit $FAILED

