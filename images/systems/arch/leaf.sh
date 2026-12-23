#!/bin/bash
# SPDX-License-Identifier: 0BSD
# The leaf of the Arch image: the general part for systemd, and the keys of
# pacman.
#
#   images/systems/arch/leaf.sh ROOT      (images/systems/build.sh calls it)
#
# Exit codes: 0 done, 1 a step failed.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
root=$1
die() { echo "arch: $*" >&2; exit 1; }
in_root() { env -i PATH=/usr/sbin:/usr/bin LC_ALL=C SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH" chroot "$root" "$@"; }

"$here/../lib/systemd.sh" "$root" "$here/files"

# pacman trusts a package key that a key of this machine has signed. That key
# is a secret, so an image cannot have it. In its place the build key of Arch
# Linux ARM is trusted directly. When the user updates the keyring package, a
# hook makes the key of the machine (files/etc/pacman.d/hooks).
gpg=/etc/pacman.d/gnupg keys=/usr/share/pacman/keyrings
rm -rf "${root:?}$gpg"
install -d -m 755 "$root$gpg"
g() { in_root gpg --homedir $gpg --batch --quiet --no-permission-warning --faked-system-time "$SOURCE_DATE_EPOCH" "$@"; }
printf 'no-greeting\nno-permission-warning\nkeyserver-options timeout=10\n' >"$root$gpg/gpg.conf"
touch "$root$gpg/pubring.gpg"
g --import $keys/archlinuxarm.gpg
sed -E 's/:[0-9]+:$/:6:/' "$root$keys/archlinuxarm-trusted" >"$root/tmp/trust"
g --import-ownertrust /tmp/trust
rm "$root/tmp/trust"
g --check-trustdb
[ -n "$(g --list-keys --with-colons | grep '^pub:u:')" ] || die "the build key is not trusted"
in_root gpgconf --homedir $gpg --kill all
find "$root$gpg" -name '*~' -delete
find "$root$gpg" \( -name 'S.*' -o -name '*.lock' -o -name random_seed \) -delete
chmod 644 "$root$gpg"/*.gpg

# The time of the installation is the time of the image.
sed -i "/^%INSTALLDATE%\$/{n;s/.*/$SOURCE_DATE_EPOCH/}" "$root"/var/lib/pacman/local/*/desc
rm -f "$root/var/log/pacman.log"
