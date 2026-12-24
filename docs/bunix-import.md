# Import a Linux machine

Run the maker in a disposable Debian machine with a writable data disk.
Use the SDK call shown below. Pass each argument separately.

```js
const process = await vm.spawn("/usr/lib/podos/guest", ["import", source], {
  pty: false, user: "root",
});
```

Use `-` for an archive. Pipe the selected file into `process.stdin` and close
the stream at EOF. A guest path can name a regular archive or an OCI layout
directory. Use an absolute path. For a registry use a fully qualified image
reference such as `docker.io/library/fedora:latest`. Close stdin immediately
for a path or registry. The maker needs temporary space on the data disk.

Read stdout and stderr at the same time. Both carry bytes. Split stderr at LF
and decode each line as UTF-8. Show the progress lines as plain text. The
last line is a JSON object. Stdout uses the following framing for each volume.

1. Read an ASCII decimal byte count followed by LF.
2. Read exactly that many bytes. Stream them into a temporary image store
   entry and compute SHA-256. The next count starts at the next byte.
3. Stop at EOF between volumes. Reject a partial count or volume.

Counts are positive decimal integers without leading zeros. Bound the header
to 16 digits and reject a count above the safe integer limit. SDK chunks can
split a header or contain the end of one volume and the start of another.
Wait for both streams and `process.ended`.

On success the maker exits with status 0 and sends this shape on stderr.

```json
{"ok":true,"id":"fedora","version":"42","title":"Fedora Linux","arch":"arm64","layers":[{"bytes":4096,"sha256":"<64 lowercase hex digits>"}]}
```

The list includes the base first, then the image layers from bottom to top,
then the bunix integration layer. Attach the first volume as the root.
It carries the label `kwroot` and the identity files that the initramfs reads
before it mounts the overlay. The other volumes carry ordered labels
`kwlayer-NN`. Keep the full list with the machine. The SDK accepts 16 disks. The maker
combines the oldest input layers when there are more than 13. Reserve one
disk for writable data. Each additional attached disk needs a free slot.

On failure the maker exits with a nonzero status. Its last line has the shape
`{"ok":false,"code":"architecture","detail":"The image has no arm64 Linux system."}`.

| Code | What it means for the person |
| --- | --- |
| `source` | there is no such file or public image (HTTP 401, 403, 404) |
| `network` | the line to the registry broke three times; try again |
| `registry` | the registry answered with another error |
| `archive`, `architecture`, `digest` | the source is damaged or no Linux; is not for arm64; does not match its sum |
| `space` | the data disk is full |
| `busy`, `missing`, `erofs`, `io`, `usage` | another import runs; a tool is missing; a fault of the maker or of the disk |

A lost session can end without a result. Publish a machine only after a
successful exit and an exact match of every size and digest in order. On a
cut, discard partial volumes. Retry with the same source. A complete volume
can be reused by its verified digest.
