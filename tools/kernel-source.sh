#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Unpacks the newest point release of a kernel series below the current directory and prints the
# absolute path of its tree. kernel.org publishes only the latest point release of each series in
# releases.json, an EOL one until it drops the series, and lists it later in the series'
# sha256sums.asc, which names a truncated download as one: the release fetched from the CDN is the
# newest sha256sums.asc lists.
# Usage: bash tools/kernel-source.sh <series>

set -euo pipefail

series=$1
escaped=${series//./\\.}
curl -fsSL --retry 3 --retry-all-errors -o releases.json https://www.kernel.org/releases.json
grep -qE "\"$escaped\.[0-9]+\"" releases.json || { echo "no maintained release for kernel series $series" >&2; exit 1; }
cdn="https://cdn.kernel.org/pub/linux/kernel/v${series%%.*}.x"
curl -fsSL --retry 3 --retry-all-errors -o sha256sums.asc "$cdn/sha256sums.asc"
version=$(sed -nE "s/^[0-9a-f]{64}  linux-($escaped\.[0-9]+)\.tar\.xz$/\1/p" sha256sums.asc | sort -V | tail -1)
test -n "$version" || { echo "no checksum for a point release of kernel series $series" >&2; exit 1; }
tarball="linux-$version.tar.xz"
sum=$(awk -v f="$tarball" '$2 == f' sha256sums.asc)
echo "Fetching $tarball" >&2
for try in 1 2 3; do
	curl -sSL --retry 3 -o "$tarball" "$cdn/$tarball" && echo "$sum" | sha256sum -c --quiet - >&2 && break
	test "$try" -lt 3 || { echo "$tarball does not match its checksum" >&2; exit 1; }
	sleep 60
done
tar xf "$tarball"
echo "$PWD/linux-$version"

