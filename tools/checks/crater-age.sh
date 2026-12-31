#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Names a crater mount that does not hold the crater commit the mounted luaebpf records, since a Lunatik
# tree builds luaebpf from the tree's own crater and not from the one luaebpf records. A mount newer than
# the recorded commit holds it and passes. A run that cannot tell says so: where the clone at crater/ or
# luaebpf/ lacks a commit, which it names, and where a shallow crater/ does not show that the mount holds
# the recorded one. Prints the one finding and exits 1.
#
# Reads the mounts of <commit>, by default those of the index, which holds the pull request's diff in the
# Checks workflow. Run from the top of the tree.
#
# Usage: bash tools/checks/crater-age.sh [<commit>]

needs() {
	git -C "$1" cat-file -e "$2^{commit}" 2>/dev/null && return
	echo "cannot tell: the clone at $1/ does not have the commit $2"
	exit 1
}

mounted=$(git rev-parse "$1:crater") && luaebpf=$(git rev-parse "$1:luaebpf") || exit 1
needs luaebpf "$luaebpf"
recorded=$(git -C luaebpf rev-parse "$luaebpf:crater") || exit 1
needs crater "$recorded"
needs crater "$mounted"
git -C crater merge-base --is-ancestor "$recorded" "$mounted" && exit 0
if [ "$(git -C crater rev-parse --is-shallow-repository)" = true ]; then
	echo "cannot tell: the clone at crater/ is shallow: fetch its history with git -C crater fetch --unshallow"
	exit 1
fi
echo "crater: the mount at $mounted does not hold $recorded, which luaebpf $luaebpf records: move the mount crater to $recorded or to a commit that holds it"
exit 1

