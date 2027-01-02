#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by examples-touched.sh and consumers.sh, which name the scripts a change reaches: the Lua
# modules a changed file defines, and those a script reaches them through without requiring them, a
# library that requires one, as netlink reaches netlink.rt.route, and a binding that hands its objects
# to a callback, as netfilter and tc hand an skb (#1264). Run from the top of the tree. The change is
# the one from CHECK_BASE to the working tree, or to the commit CHECK_HEAD when it is set, as a guard
# sets it for a pull request whose head the checkout does not hold.

CHECK_BASE=${CHECK_BASE:-origin/master}

# <file> as the change leaves it, or as the base has it when the change deletes it
head_or_base() {
	if [ -n "$CHECK_HEAD" ]; then git show "$CHECK_HEAD:$1"; elif [ -f "$1" ]; then cat "$1"; else false; fi 2>/dev/null ||
		git show "$CHECK_BASE:$1" 2>/dev/null
}

# the files of the git pathspecs <path>... that hold a match of the extended regex <pattern>, a whole
# word with -w, as the change leaves them
holding() {
	local word=
	[ "$1" = -w ] && word=-w && shift
	local pattern=$1
	shift
	if [ -n "$CHECK_HEAD" ]; then
		git grep -l $word -E "$pattern" "$CHECK_HEAD" -- "$@" | sed 's/^[^:]*://'
	else
		git grep --no-index -l $word -E "$pattern" -- "$@"
	fi 2>/dev/null
}

# the modules a move of crater's mount changes: those of its lib/, and the linux.* tables of the specs it
# changes, or of every spec when it changes the generator; fails where this checkout cannot read both commits
crater_modules() {
	local base head changed specs file every=""
	read -r base head < <(git diff --submodule=short "$CHECK_BASE" $CHECK_HEAD -- crater 2>/dev/null |
		sed -nE 's/^[-+]Subproject commit ([0-9a-f]+)$/\1/p' | paste -sd' ')
	# a crater up to v0.3.0 holds autogen.lua at its root and the rest in autogen/
	changed=$(git -C crater diff -U0 "$base" "$head" -- {autogen,generator}/specs.lua 2>/dev/null) &&
		specs=$(git -C crater show "$head:generator/specs.lua" 2>/dev/null ||
			git -C crater show "$head:autogen/specs.lua" 2>/dev/null) || return 1
	git -C crater diff --quiet "$base" "$head" -- {,generator/}autogen.lua {autogen,generator}/{lists.lua,Kbuild} || every=1
	for file in $(git -C crater diff --name-only --no-renames "$base" "$head" -- lib); do defined_modules "$file"; done
	changed=$(sed -nE 's/^@@ -[0-9,]+ \+([0-9]+)(,([0-9]+))? @@.*/\1:\3/p' <<< "$changed" | paste -sd' ')
	awk -v changed="$changed" -v every="$every" '
	BEGIN {
		n = split(changed, hunks, " ")
		for (i = 1; i <= n; i++) {
			split(hunks[i], h, ":")
			for (l = h[1]; l < h[1] + (h[2] == "" || h[2] == 0 ? 1 : h[2]); l++)
				hit[l] = 1
		}
	}
	/^\t\{/ { spec++ }
	match($0, /module = "[^".]+/) { table[spec] = substr($0, RSTART + 10, RLENGTH - 10) }
	hit[NR] { touched[spec] = 1 }
	END {
		for (s = 1; s <= spec; s++)
			if ((every || touched[s]) && table[s] != "")
				print "linux." table[s]
	}' <<< "$specs"
}

# the modules <file> defines, one a line: a binding by its LUNATIK_NEWLIB name, with the dot require
# spells for its underscore, a library by its path, the core's files by lunatik
defined_modules() {
	case "$1" in
		lib/luacrypto_*.c) echo crypto ;;
		lib/lua*.c) head_or_base "$1" | sed -nE 's/^(LUNATIK|LUAKFUNC)_NEWLIB\(([a-z0-9_]+),.*/\2/p;
			s/^LUNATIK_OPENER\(([a-z0-9_]+)\);.*/\1/p' | head -1 | tr _ . ;;
		lib/*.lua) local m=${1#*/}; m=${m%.lua}; echo "${m//\//.}" ;;
		include/lunatik*.h|lunatik_*.[ch]) echo lunatik ;;
		crater) crater_modules ;;
	esac
}

# queues <file> for reaching_modules unless it is already seen, through that caller's own locals
reach() {
	case "$seen" in *" $1 "*) return ;; esac
	seen="$seen$1 "
	queue+=("$1")
}

# the modules <file> defines and the ones through which a script reaches them without requiring them, a library
# that requires one or a binding that builds its objects, one a line; fails, printing why, at a move of crater
# this checkout cannot read
reaching_modules() {
	if [ "$1" = crater ] && ! crater_modules > /dev/null; then
		echo "crater: this checkout cannot read both commits of the move, so the modules it changes cannot be listed; run git submodule update --init crater, then git -C crater fetch"
		return 1
	fi
	local queue=("$1") seen=" $1 " file mod next
	while [ ${#queue[@]} -gt 0 ]; do
		file=${queue[0]}
		queue=("${queue[@]:1}")
		for mod in $(defined_modules "$file"); do
			echo "$mod"
			for next in $(holding "require\(\"${mod//./\\.}\"\)" 'lib/*.lua'); do
				reach "$next"
			done
		done
		case "$file" in lib/lua*.c) ;; *) continue ;; esac
		for next in $(holding -w "$(basename "$file" .c)_(new|attach)" 'lib/lua*.c'); do
			reach "$next"
		done
	done | sort -u
}

