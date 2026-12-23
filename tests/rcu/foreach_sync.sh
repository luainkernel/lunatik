#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# rcu.foreach() walks a table, its callback removing entries, while another kthread
# reads the table by index. foreach_sync creates the table and spawns
# foreach_sync_clean, which on every turn stores a data object holding the current
# millisecond, under that millisecond as the key, and walks the table, removing each
# entry more than 500 ms old. foreach_sync looks up a random millisecond of the last
# second, so an entry it finds may be one the walk is removing, and at most once a
# second reads the object it found and prints its age. The two run for a few seconds: an
# error raised in either, a kernel warning or an oops in dmesg fails the case, and the
# ages printed are not checked. A walk against a writer on another kthread is
# object_grace.sh's.
#
# Usage: sudo bash tests/rcu/foreach_sync.sh

DIR="$(dirname "$(readlink -f "$0")")"

source "$DIR/../lib.sh"

SLEEP=5

cleanup() {
	lunatik stop tests/rcu/foreach_sync_clean 2>/dev/null
	lunatik stop tests/rcu/foreach_sync       2>/dev/null
}
trap cleanup EXIT
cleanup

ktap_header
ktap_plan 1

mark_dmesg
echo "# spawning foreach_sync (reader) and foreach_sync_clean (writer) kthreads..."
lunatik spawn tests/rcu/foreach_sync
echo "# running concurrently for ${SLEEP}s (timestamps from reader appear in dmesg)..."
sleep $SLEEP
echo "# stopping kthreads..."
cleanup

if check_dmesg; then
	ktap_pass "rcu/foreach_sync"
fi

ktap_totals

