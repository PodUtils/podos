#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Run on the host, without starting a guest or mounting a filesystem.
set -eu
here=$(CDPATH='' cd -- "$(dirname "$0")" && pwd)
agent=$here/../files/agent
tool=$agent/usr/lib/podos/data-disk
[ -z "$(sh "$tool" --parse 'root=/dev/ubda ro')" ]
[ "$(sh "$tool" --parse 'quiet podos.data=disk:STATE-1 root=/dev/ubda')" = STATE-1 ]
for spec in 'podos.data' 'podos.data=' 'podos.data=disk:' 'podos.data=disk:/root' \
	'podos.data=disk:12345678901234567' 'podos.data=hostfs:dir' 'podos.data=disk:A podos.data=disk:B'; do
	if sh "$tool" --parse "$spec" >/dev/null 2>&1; then echo "accepted $spec" >&2; exit 1; fi
done
printf 'podos data: command-line cases pass\n'
