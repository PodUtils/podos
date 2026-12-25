# Systems and features

Each system has a package catalogue in `images/systems/SYSTEM/features.json`. Each entry lists its dependencies, package names and a command to run as the desktop user. Ubuntu uses the arm64 Firefox package pinned in `ubuntu/firefox.deb.lock`. Arch and Alpine use the archives listed in their respective `features.lock` files.

The desktop uses Xorg and IceWM. Ubuntu and Arch use systemd. Alpine uses OpenRC. The office feature includes Writer, Calc and Impress. The media feature includes GIMP. The desktop build requires a static arm64 desktop agent.

## Build and test

Build the shared desktop features first. Set GUI to the page checkout. Run the image build on a native arm64 Docker host.

```sh
OUT="$PWD/.work/gui" ARCH=arm64 "$GUI/desktop/build.sh" features
FEATURES="$PWD/.work/gui/features" images/systems/ci.sh ubuntu-features desktop
```

The build writes the base image, its machine descriptor, a feature disk for each dependency and a final selection disk. The selection JSON records the disks in mount order. Its base field identifies the reference root tar. The image ID ends with the first 16 digits of that hash. Each EROFS disk has its own SHA-256 digest.

Use the release kernel and its matching SDK to boot a fresh data disk with the selection.

```sh
dir=.work/images/out/ubuntu-features-arm64
MEM=1024 LONG=1 timeout 240 node images/systems/features-test.mjs \
  "$SDK" "$BUNDLE" "$dir/ubuntu-arm64.kwroot.erofs" "$dir/ubuntu-desktop.json" --checks-only
```

The final selection supplies its package database and generated caches. The guest subtracts the base and selection package lists from the package manager's manual list. On a fresh selection, `guest manual` must return an empty packages array.

Read `ubuntu-desktop.sizes.tsv` for the size of each disk. The EROFS column gives transfer bytes. The other columns count regular file bytes before compression. The boot column counts full files named in the recorded boot list. Documents and locales remain available from the distribution archive.
