#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Builds, in the empty directory <dir>, the repository crater-age.cases reads: the branches of crater.sh, a
# repository luaebpf/, whose commits each record a commit of crater, and the branches that mount both:
#   older, equal, newer, diverged: the mounted crater is the parent of the commit the mounted luaebpf
#     records, that commit, its child, or its sibling
#   unrecorded: the mounted luaebpf records a commit crater/ does not have
#   unfetched: the mount of crater is at a commit crater/ does not have
#   uncloned: the mount of luaebpf is at a commit luaebpf/ does not have
# It leaves the repository as the Checks workflow leaves a pull request's, HEAD on the base and the diff
# staged: HEAD on equal, the index that of older.
#
# Usage: bash tools/checks/cases/crater-age.fixture.sh <dir>

cases=$(cd "$(dirname "$0")" && pwd)
cd "$1" || exit 1
export GIT_AUTHOR_NAME=cases GIT_AUTHOR_EMAIL=cases@example.invalid
export GIT_COMMITTER_NAME=cases GIT_COMMITTER_EMAIL=cases@example.invalid
git init -q -b master . && git commit -q --allow-empty -m tree || exit 1
. "$cases/crater.sh"
git init -q -b master luaebpf || exit 1

# the commit of luaebpf/ that records crater at <commit>
record() {
	git -C luaebpf update-index --add --cacheinfo "160000,$1,crater" &&
		git -C luaebpf commit -q --allow-empty -m "$1" && git -C luaebpf rev-parse HEAD
}

first=$(record "$(git -C crater rev-parse master)") || exit 1
child=$(record "$(git -C crater rev-parse list)") || exit 1
absent=$(record 0123456789abcdef0123456789abcdef01234567) || exit 1
mount older mounted "$child" luaebpf
mount equal mounted "$first" luaebpf
mount newer list "$first" luaebpf
mount diverged generator "$child" luaebpf
mount unrecorded mounted "$absent" luaebpf
mount uncloned mounted 0123456789abcdef0123456789abcdef01234567 luaebpf
mount unfetched lost "$first" luaebpf
git reset -q --soft equal && git read-tree older

