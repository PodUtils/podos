# The seed: what the host tells the machine

The seed is the directory of the host that the machine sees as `/seed`:
`hostfs.seed=/host/path` on the kernel command line, or in QEMU the 9p share with
the tag `seed`. No other word is needed. The directory and
its `rw/` are real directories: a symbolic link that leaves the share cannot be
mounted (`Too many levels of symbolic links`, or `a path prefix is not a
directory`), and no option of `hostfs` permits
it. The machine must also be able to
write to `rw/`: it does so as the user of the kernel. When one of the two is wrong,
the console says so, and each change of the state. `/usr/lib/podos/vm-seed` in the image
reads it at each boot, before the network, SSH and Docker. A machine without a
seed boots too, and says so on the console.

## Versions

This text is version 3. `ubuntu-vm-amd64-artifact.json` holds the version that
an image takes (`seed.version`), and the machine writes it to `rw/state`. An image takes one version: a host writes for the image that it
starts.

* Each file is optional. An image ignores a file that it does not know.
* The host can write `version` with the version that it means. When the image
  takes less, `rw/problems` says so. The machine boots all the same.

## What the host writes

The machine only reads these files. It takes them at each boot.

| File | Version | What |
| --- | --- | --- |
| `hostname` | 1 | the name of the machine |
| `authorized_keys` | 1 | each line is added for root and agent, when it is not there. A key that the owner of the machine takes out comes back at the next boot: use `once/` for it |
| `mounts` | 1 | lines `/NAME[/DIRECTORY] PLACE`: `NAME` is a share of the host (`hostfs.NAME=`) |
| `mirror` | 1 | the address of a package mirror, one time for each machine |
| `modules/modules.builtin*` | 1 | what is built into the kernel, so that `modprobe NAME` succeeds. They belong to one kernel file: renew both together, from `TARGET-modules.builtin*` of the release. The machine takes what is here for the kernel that runs, also an old list |
| `expires` | 1 | the time at which the machine ends, as `date -d` reads it, for the login |
| `notice` | 1 | more text for the login |
| `version` | 2 | the version of the seed that the host writes: a number |
| `once/hostname` | 2 | a name that the machine takes one time. The owner can change it. Another value in this file is taken again |
| `once/authorized_keys` | 2 | keys that the machine takes one time each. A key that the owner takes out stays out |
| `ca/*.crt` | 2 | CA certificates (PEM, one or more in a file) for the trust store of the system, for example of a proxy that opens TLS |
| `proxy` | 2 | lines `http_proxy=URL`, `https_proxy=URL`, `no_proxy=LIST` |
| `driver/` | 3 | the user-space part of the NVIDIA driver of the host, as `vm/gpu/driver-files.sh` makes it (`README.md`, "A GPU of the host"). It goes to `/usr/local/nvidia` again when it changes |
| `ipv6` | 2 | one line `ADDRESS/PREFIX GATEWAY [RESOLVER]`: IPv6 beside the fixed IPv4 |

`ca/`: each certificate must be a CA and valid now, else `rw/problems` names
it. With a certificate, `SSL_CERT_FILE`, `REQUESTS_CA_BUNDLE`,
`CURL_CA_BUNDLE`, `PIP_CERT` and `NODE_EXTRA_CA_CERTS` name the trust store,
for programs that bring a store of their own.

`proxy`: the variables, in small and capital letters, are in `/etc/environment`
(each login, `sudo`, `cron`), and Docker, containerd, tailscaled and `apt` use
them. A container gets no proxy: its owner sets one in `~/.docker/config.json`.
All programs of the machine can read the address, also a password in it.
With `--fence`, passt does not lead to a proxy at a private address.

`ca/`, `proxy` and `ipv6` are what the seed says now: without the file, the
next boot takes the setting back. Other lines of `/etc/environment` stay.

`ipv6` needs a passt without `-4` (`README.md`, "Use").

## `rw/`: both sides

The machine can write only to `rw/`, a directory that the host makes. A file is
moved into place, so the host never reads half of one. The machine writes its
files again at each boot. A file that is older than the start of the kernel is of
the life before.

| File | Version | Who writes | What |
| --- | --- | --- | --- |
| `rw/expires`, `rw/notice` | 1 | host | as above: the host can change them at any moment, and a login shows it at most 10 s later |
| `rw/saved` | 1 | host | one line for the login: what the host saved last (`STATE.md`) |
| `rw/ts-key` | 1 | host | a Tailscale key: the machine joins the tailnet, then deletes the file |
| `rw/tailnet-ip` | 1 | machine | the address on the tailnet. Also when tailscaled gets it later, within 10 s |
| `rw/state` | 2 | machine | how the machine is: "`rw/state`" below |
| `rw/ssh-host-keys` | 2 | machine | the public SSH host keys, one on each line, before sshd starts |
| `rw/problems` | 2 | machine | one line for each file of the seed that the machine did not take, with the reason. No file: no problem |

### `rw/state`

Lines `NAME=VALUE`, for a launcher that reads them with `sed` or in a program. The
machine writes the file before sshd starts, then each second until the boot is
over, then each 10 s, and one last time at the end of a shutdown. A busy disk
does not stop it: the file is not on the disk of the machine. A reader ignores a
name that it does not know.

| Line | Value |
| --- | --- |
| `state=` | `starting`; `running`: all units are up; `degraded`: some failed; `stopping`; at the end `reboot`, `poweroff` or `halt`. Other words of `systemctl is-system-running` can come too |
| `time=` | when the machine wrote the file, in seconds since 1970, by the clock of the machine |
| `boot=` | the boot id of this life |
| `last=` | how the life before ended: `reboot`, `poweroff`, `halt`, or `lost`: with no shutdown. `unknown`: the file of that life is not there |
| `seed=` | the version of the seed that the image takes |
| `failed=` | the units that failed, with spaces between them |
| `root=` | `rw`, or `ro` after a fault of the disk: the machine then stores nothing |
| `host_free_mb=`, `host_short=` | `uml-inproc` only: the memory that the host has left, and `1` when that is less than the machine leaves to others (at most 900 MiB, `README.md`). It then gives memory back |

The host keys as a `known_hosts` file, for a login that trusts nothing else:

```sh
sed 's/^/[127.0.0.1]:2022 /' seed/rw/ssh-host-keys >known_hosts
ssh -p 2022 -o StrictHostKeyChecking=yes -o UserKnownHostsFile=known_hosts agent@127.0.0.1
```

Do not read the disk of a machine that runs: ext4 has parts of its data only in
the memory of the guest, and the checksums on the disk do not fit then.

## What the host can call, as root through SSH

* `/usr/lib/podos/vm-seed keys`, keys on its input: adds them now.
* `systemctl start podos-vm-tailnet`: does `rw/ts-key` and `rw/tailnet-ip` now.
* `/usr/lib/podos/vm-seed grow`: `/` takes the new size of the disk now, and not
  within 10 s.
* `mount -t hostfs -o /DIRECTORY none PLACE`: a directory that came later.
