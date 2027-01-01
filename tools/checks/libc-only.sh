#!/usr/bin/env bash
#
# SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Names what a header of include/ declares past the C library it stands in for: a definition under a
# lunatik_ or LUNATIK_ name, its include guard aside, and a function of the C library declared with other
# types, or as a macro of another number of arguments. The host's header of the same name is what a
# declaration is compared with, by gcc, which refuses the second one. A macro that keeps the number of
# arguments, a function the host declares in another header and a name that is neither Lunatik's nor the C
# library's are the review's. Prints one finding per line and exits 1 when there are any. Files outside
# include/, and Lunatik's own headers there, lunatik*.h, are skipped silently, so callers can pass any
# path.
#
# Usage: bash tools/checks/libc-only.sh <file>...

status=0

for file in "$@"; do
	case "$file" in
		*/usr/include/*|include/lunatik*.h|*/include/lunatik*.h) continue ;;
		include/*.h|*/include/*.h) ;;
		*) continue ;;
	esac
	[ -f "$file" ] || continue
	command -v gcc > /dev/null || { echo "libc-only: not run, it needs gcc"; exit 0; }

	# the C that gcc reads: an #error for each name of Lunatik's, and for each function and function-like
	# macro a probe that says whether the C library has the name, its declaration after it
	header=${file##*/} awk '
	function emit(text) { printf "#line %d \"%s\"\n%s\n", at, FILENAME, text }
	function own(name) { emit("#error \"" name ": a name of Lunatik\047s own\"") }
	BEGIN {
		header = ENVIRON["header"]
		printf "#define _GNU_SOURCE\n#if __has_include(<%s>)\n#include <%s>\n#endif\n", header, header
	}
	{ at = NR }
	/^#[ \t]*define[ \t]/ {
		sub(/^#[ \t]*define[ \t]+/, "")
		name = $0
		sub(/[^A-Za-z0-9_].*/, "", name)
		rest = substr($0, length(name) + 1)
		if (name ~ /^(lunatik|LUNATIK)_/) {
			if (name !~ /_h$/ || rest !~ /^[ \t]*$/)
				own(name)
		}
		else if (rest ~ /^\(/) {
			sub(/\).*/, "", rest)
			args = substr(rest, 2)
			gsub(/[^,]+/, "0", args)
			emit("void probe" at "(void) { (" name ")(" args "); }")
		}
		next
	}
	/^[A-Za-z_}]/ {
		decl = $0
		while (gsub(/\(/, "(", decl) > gsub(/\)/, ")", decl) && (getline more) > 0)
			decl = decl " " more
		sub(/[{;].*/, "", decl)
		head = decl
		sub(/[(=[].*/, "", head)
		name = head
		sub(/[ \t]+$/, "", name)
		sub(/.*[^A-Za-z0-9_]/, "", name)
		if (name ~ /^(lunatik|LUNATIK)_/)
			own(name)
		else if (substr(decl, length(head) + 1, 1) == "(" && decl !~ /^typedef/) {
			emit("void probe" at "(void) { (void)&(" name "); }\n#undef " name)
			emit(decl ";")
		}
	}
	' "$file" | LC_ALL=C gcc -fsyntax-only -x c - 2>&1 | awk '
	!/: error: / { next }
	{
		at = $0
		sub(/:[0-9]+: error: .*/, "", at)
		message = $0
		sub(/.*: error: /, "", message)
	}
	message ~ /^#error/ {
		gsub(/^#error "|"$/, "", message)
		print at ": " message
		found = 1
	}
	message ~ /undeclared/ { other[at] = 1 }
	message ~ /^(conflicting types|too (few|many) arguments|unknown type name)/ { where[++n] = at; what[n] = message }
	END {
		for (i = 1; i <= n; i++)
			if (!(where[i] in other)) {
				print where[i] ": another signature than the C library\047s: " what[i]
				found = 1
			}
		exit found
	}
	' || status=1
done

exit $status

