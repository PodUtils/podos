#!/bin/bash
# SPDX-License-Identifier: 0BSD
# Refresh the desktop caches after each feature in the selection.
set -euo pipefail
root=$(realpath "${1:?image root}")
[ "$root" != / ] && [ -d "$root/usr" ] || exit 64
in_root() { chroot "$root" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root LC_ALL=C "$@"; }
must() { [ -s "$root/$1" ] || { echo "missing desktop cache: $1" >&2; exit 1; }; }
tool() {
    local name=$1 file
    shift
    for file in "/usr/bin/$name" "/usr/lib/$name" "$@"; do
        [ -x "$root$file" ] || continue
        echo "$file"
        return
    done
    echo "missing desktop program: $name" >&2
    return 1
}
case "$SYSTEM" in
debian|ubuntu) lib=/usr/lib/aarch64-linux-gnu ;;
arch|alpine) lib=/usr/lib ;;
*) exit 64 ;;
esac
msg=$(in_root /usr/lib/podos/web-desktop-agent --help 2>&1) || true
case $msg in usage:*) ;; *) echo "desktop agent failed: $msg" >&2; exit 1 ;; esac
if [ "$SYSTEM" != alpine ]; then in_root systemctl enable web-desktop-menu.path; fi
find "$root/usr/share/fonts" -newermt "@$SOURCE_DATE_EPOCH" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
in_root fc-cache -s -f
compgen -G "$root/var/cache/fontconfig/*.cache-*" >/dev/null
for d in "$root"/usr/share/icons/*/; do
    [ ! -f "$d/index.theme" ] || in_root gtk-update-icon-cache -q -f "${d#"$root"}"
done
must usr/share/icons/Adwaita/icon-theme.cache
schema=$(tool glib-compile-schemas "$lib/glib-2.0/glib-compile-schemas")
in_root "$schema" /usr/share/glib-2.0/schemas
must usr/share/glib-2.0/schemas/gschemas.compiled
pixbuf=$(tool gdk-pixbuf-query-loaders "$lib/gdk-pixbuf-2.0/gdk-pixbuf-query-loaders")
# Some builds have no external loader modules.
if [ -d "$root$lib/gdk-pixbuf-2.0/2.10.0/loaders" ]; then
    in_root "$pixbuf" --update-cache
    must "$lib/gdk-pixbuf-2.0/2.10.0/loaders.cache"
fi
gtk=$(tool gtk-query-immodules-3.0 "$lib/libgtk-3-0t64/gtk-query-immodules-3.0" "$lib/libgtk-3-0/gtk-query-immodules-3.0" "$lib/gtk-3.0/gtk-query-immodules-3.0")
in_root "$gtk" --update-cache
must "$lib/gtk-3.0/3.0.0/immodules.cache"
in_root update-mime-database /usr/share/mime
must usr/share/mime/mime.cache
in_root update-desktop-database -q /usr/share/applications
must usr/share/applications/mimeinfo.cache
in_root /usr/lib/podos/web-desktop menu
must var/lib/podos/web-menu
cache=$(in_root env FC_DEBUG=128 fc-match sans)
if grep -qi 'scanning dir /usr/share/fonts' <<<"$cache"; then
    echo "fontconfig rebuilt the cache" >&2
    exit 1
fi
