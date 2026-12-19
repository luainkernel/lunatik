#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Fails on an option requested of a kernel's configuration that its .config does not hold: kconfig
# drops one whose dependency is unmet without a word, and the build passes without it. An option no
# Kconfig of the series defines, as SCHED_CLASS_EXT before v6.12, is not required.
# Run from the kernel tree, with the CONFIG_<name>=<value> lines on stdin; other lines are ignored.
# Usage: bash tools/kconfig-held.sh < <options>

status=0
while read -r option; do
	[[ $option == CONFIG_* ]] || continue
	symbol=${option%%=*}
	held=$(grep -E "^(# )?${symbol}[= ]" .config || true)
	case $option in
	*=n) [[ $held =~ =[ym]$ ]] || continue ;;
	*) [[ $held != "$option" ]] && grep -rqE "^\s*(menu)?config\s+${symbol#CONFIG_}\s*$" --include='Kconfig*' . || continue ;;
	esac
	echo "$option requested, .config holds ${held:-no $symbol line}"
	status=1
done
exit $status

