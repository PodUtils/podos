# Copy one live UML system COW

Run this host-side tool as the user that runs the UML machine. It copies
the file for `ubd0=COW,BASE`. It never pauses the guest. It sends only
`version` and `config ubd0` to the management console.

1. Use an unmodified, read-only base. Get its decompressed SHA-256 from
   the verified podos release. Keep that release and the backing mtime.
2. Get `uml_mconsole` from the signed
   [static-pkgs UML utilities](https://github.com/PodUtils/static-pkgs/releases/tag/uml-utilities-20070815).
   Verify its release sums and Sigstore bundle. There is no second podos
   build of the client.
3. Put the output in a **private directory on the same reflink-capable
   file system as the COW** (for example, Btrfs). Choose a new file name.
   On ordinary tmpfs or a file system with no reflink, the tool refuses
   a live copy. There is no streaming byte-copy fallback.
4. From the network namespace of the UML process, run:

   ```sh
   python3 -I kernels/checkpoint/capture.py "$HOME/.uml/$UMID" \
       "$COW" "$BASE" "$NEW_COPY" --base-sha256 "$EXT4_SHA256" \
       --mconsole "$TOOLS/bin/uml_mconsole"
   ```

The x86_64 Linux host needs Python 3.9 or newer, pidfds, readable process file
descriptors and a management-console socket. Use trusted local directories
and keep the instance, disk paths and base under your control. The server
uses a file system socket. Its client also needs its Unix datagram reply
address in the server's network namespace. Each request has a four-second
timeout by default (`--timeout SECONDS`). A process or permission check
that fails is not a successful snapshot.

The tool checks the running process, its console, and the open disk and
backing inodes. It checks the base digest. One Linux `FICLONE` operation
takes the file-system view of the COW. The tool then checks the inputs
again, syncs the copy, and links it to the new name with mode 0400. It
does not replace an existing path. Exit 0 gives a JSON receipt with the
copy's SHA-256 and size, and the base's SHA-256, size and mtime. Save
the receipt next to (not in) the disk file. If directory sync fails
after the link, the diagnostic names the published copy: check it before
retrying. An interruption can leave a private `.uml-copy-*` file.

This is a snapshot of **one host file**, not a stopped VM, a coordinated
snapshot of all disks, or an application backup. It does not flush the
guest or include RAM or `ubd1`. The checksum identifies captured bytes;
it does not prove guest file-system consistency, repair an invalid COW,
or prove another host can boot it. Use a tested kernel and exact backing
file. Keep the copy read-only and make a separate writable restoration
copy for a recovery test.

If no atomic reflink is available, shut the guest down cleanly, wait
for every disk writer to exit, and make a sparse offline copy. Do not
replace the failed reflink with `cp` against a running guest. For
application-consistent or multi-disk state, use the application's
quiesce/backup procedure or a clean shutdown. A `sysrq s`, a mconsole
`stop` reply, or an in-guest freeze alone is not proof that every host
disk write is complete.
