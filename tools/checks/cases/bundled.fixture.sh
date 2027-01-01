#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Builds, in the empty directory <dir>, the branches bundled.cases reads, each on master: code and comment
# move the mount and change a binding's code or its doc block, and binding changes the code alone.
#
# Usage: bash tools/checks/cases/bundled.fixture.sh <dir>

export GIT_AUTHOR_NAME=cases GIT_AUTHOR_EMAIL=cases@example.invalid
export GIT_COMMITTER_NAME=cases GIT_COMMITTER_EMAIL=cases@example.invalid

cd "$1" && git init -q -b master . && mkdir lib || exit 1
printf '/***\n* @usage local old\n*/\nint old;\n' > lib/luafoo.c
git add lib && git update-index --add --cacheinfo "160000,$(printf '1%.0s' {1..40}),luaebpf" &&
	git commit -q -m master || exit 1

# branch <name> <word before "old" on the line of lib/luafoo.c it changes> <digit of the mount's commit>
branch() {
	git checkout -q -b "$1" master && sed -i "s/$2 old/$2 new/" lib/luafoo.c && git add lib &&
		git update-index --cacheinfo "160000,$(printf "$3%.0s" {1..40}),luaebpf" && git commit -q -m "$1" || exit 1
}

branch code int 2
branch comment local 2
branch binding int 1

