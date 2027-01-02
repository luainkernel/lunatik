#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by the fixtures here, from the top of the repository each one builds. Creates crater/, a repository of
# its own as a submodule is, and the branches of the fixture's repository that mount it.
# The fixture's checked out branch, its index and its tracked files are left as they are.

git init -q -b master crater && mkdir -p crater/autogen crater/lib/crater || exit 1
printf 'return {\n\t{ header = "uapi/linux/foo.h", prefix = "FOO_", module = "foo" },\n}\n' > crater/autogen/specs.lua
printf 'print("foo")\n' > crater/autogen.lua
printf 'return "foo"\n' > crater/lib/crater/class.lua
printf 'A list of foo.\n' > crater/README.md
git -C crater add . && git -C crater commit -q -m unmoved || exit 1

# the branch <branch> on <base>, whose one change is the mount at <commit>
mount() {
	local index=$PWD/.git/mount
	GIT_INDEX_FILE=$index git read-tree "$2" &&
		GIT_INDEX_FILE=$index git update-index --add --cacheinfo "160000,$3,crater" &&
		git branch "$1" "$(git commit-tree -p "$2" -m "$1" "$(GIT_INDEX_FILE=$index git write-tree)")" || exit 1
}

# the layout of a crater up to v0.3.0
mount unmoved master "$(git -C crater rev-parse master)"
git -C crater mv autogen generator && git -C crater mv autogen.lua generator/ && git -C crater commit -q -m mounted || exit 1
mount mounted unmoved "$(git -C crater rev-parse master)"
mount back mounted "$(git -C crater rev-parse master~1)"
while read -r branch file; do
	git -C crater checkout -q -b "$branch" master
	sed -i 's/foo/bar/' "crater/$file"
	git -C crater commit -q -am "$branch" || exit 1
	mount "$branch" mounted "$(git -C crater rev-parse "$branch")"
done <<< $'list generator/specs.lua\ngenerator generator/autogen.lua\nmodule lib/crater/class.lua\nreadme README.md'
git -C crater checkout -q -b renamed master
git -C crater mv lib/crater/class.lua lib/crater/record.lua && git -C crater commit -q -m renamed || exit 1
mount renamed mounted "$(git -C crater rev-parse renamed)"
# a commit crater/ does not hold
mount lost mounted 0123456789abcdef0123456789abcdef01234567

