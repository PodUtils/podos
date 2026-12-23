#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""Apply the system package catalogue to a copy of the shared features."""
import json
from pathlib import Path
import shutil
import subprocess
import sys

here = Path(__file__).resolve().parent


def prepare(system, tree):
    catalog = json.loads((here / system / "features.json").read_text())
    for directory in sorted(tree.iterdir()):
        if not directory.is_dir() or directory.name not in catalog:
            continue
        name = directory.name
        entry = catalog[name]
        spec = json.loads((directory / "feature.json").read_text())
        if spec["needs"] != entry["needs"]:
            raise ValueError(f"{name}: build and setup require different features")
        (directory / f"packages.{system}").write_text("\n".join(entry["packages"]) + "\n")
        if "desktop" in [name, *entry["needs"]]:
            shutil.copyfile(here / "desktop-hook.sh", directory / "hook.sh")
    if (tree / "desktop").exists():
        files = tree / "desktop/files"
        agent = files / "usr/lib/podos/web-desktop-agent"
        header = subprocess.check_output(["readelf", "-hlWd", agent], text=True)
        if "AArch64" not in header or "INTERP" in header or "(NEEDED)" in header:
            raise ValueError("the desktop needs a static arm64 agent")
        if system != "debian":
            for name in ("menu", "toolbar"):
                path = files / "etc/X11/icewm" / name
                path.write_text(path.read_text().replace("firefox-esr", "firefox"))
        if system == "arch":
            unit = files / "usr/lib/systemd/user/web-desktop-x.service"
            unit.write_text(unit.read_text().replace("/usr/lib/xorg/Xorg", "/usr/lib/Xorg"))
        if system == "alpine":
            shutil.rmtree(files / "usr/lib/systemd", ignore_errors=True)
            shutil.copytree(here / "alpine/desktop", files, dirs_exist_ok=True)
            for name in ("menu", "toolbar", "preferences"):
                path = files / "etc/X11/icewm" / name
                text = path.read_text().replace("l3afpad", "mousepad")
                text = text.replace("/usr/bin/systemctl --user stop web-desktop.target", "sudo -n /usr/lib/podos/web-desktop stop")
                path.write_text(text.replace("systemctl --user stop web-desktop.target", "sudo -n /usr/lib/podos/web-desktop stop"))
        if system in ("alpine", "arch"):
            shutil.copytree(files / "etc/X11/icewm", files / "etc/icewm", dirs_exist_ok=True)
    if system == "ubuntu" and (tree / "firefox").exists():
        shutil.copyfile(here / system / "firefox.deb.lock", tree / "firefox/debs.ubuntu")
        dest = tree / "firefox/files/etc/apt/preferences.d"
        dest.mkdir(parents=True, exist_ok=True)
        (dest / "mozilla-firefox").write_text("Package: firefox\nPin: release o=Ubuntu\nPin-Priority: -1\n")
        prefs = tree / "firefox/files/usr/lib/firefox/defaults/pref"
        prefs.mkdir(parents=True, exist_ok=True)
        (prefs / "bunix.js").write_text('pref("browser.startup.homepage", "file:///usr/share/web-desktop/start.html");\n')
        old = tree / "firefox/files/usr/share/firefox-esr"
        if old.exists():
            shutil.rmtree(old)


if __name__ == "__main__":
    prepare(sys.argv[1], Path(sys.argv[2]))
