# The seed: what the host tells the machine

The seed is a directory of the host. `podos.hostseed=DIR` on the kernel
command line names it, below `hostfs=` (in QEMU: below the 9p share with the
tag of its first name). `/usr/lib/podos/vm-seed` in the image reads it at each
boot, before the network, SSH and Docker. A machine without a seed boots too.

`podos-vm.seed=DIR` and `colab.seed=DIR` are other names of the same word.

## Versions

This text is version 2. `ubuntu-vm-amd64-artifact.json` holds the version that
an image takes (`seed.version`; an image without this field takes version 1),
and the machine writes it to `rw/version` at each boot.

* Each file is optional. An image ignores a file that it does not know. So a
  new version adds files, and a host can write for the newest version.
* A file that is there keeps its name and its form in all versions.
* The host can write `version` with the version that it means. When the image
  takes less, `rw/problems` says so. The machine boots all the same.

## What the host writes

The machine only reads these files. It takes them at each boot.

| File | Version | What |
| --- | --- | --- |
| `hostname` | 1 | the name of the machine |
| `authorized_keys` | 1 | each line is added for root and agent, when it is not there. A key that the owner of the machine takes out comes back at the next boot: use `once/` for it |
| `mounts` | 1 | lines `DIRECTORY PLACE`: hostfs mounts of the host |
| `mirror` | 1 | the address of a package mirror, one time for each machine |
| `modules/modules.builtin*` | 1 | what is built into the kernel, so that `modprobe NAME` succeeds. Each kernel release has these files |
| `expires` | 1 | the time at which the machine ends, as `date -d` reads it, for the login |
| `notice` | 1 | more text for the login |
| `version` | 2 | the version of the seed that the host writes: a number |
| `once/hostname` | 2 | a name that the machine takes one time. The owner can change it. Another value in this file is taken again |
| `once/authorized_keys` | 2 | keys that the machine takes one time each. A key that the owner takes out stays out |
| `ca/*.crt` | 2 | CA certificates (PEM, one or more in a file) for the trust store of the system, for example of a proxy that opens TLS |
| `proxy` | 2 | lines `http_proxy=URL`, `https_proxy=URL`, `no_proxy=LIST` |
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

The machine can write only to `rw/`. A file is moved into place, so the host
never reads half of one. Delete what a machine wrote before you start it again,
so that an old file does not pass as a new one.

| File | Version | Who writes | What |
| --- | --- | --- | --- |
| `rw/expires`, `rw/notice` | 1 | host | as above, read at each login: the host can change them at any moment |
| `rw/saved` | 1 | host | one line for the login: what the host saved last (`STATE.md`) |
| `rw/ts-key` | 1 | host | a Tailscale key: the machine joins the tailnet, then deletes the file |
| `rw/tailnet-ip` | 1 | machine | the address on the tailnet. Also when tailscaled gets it later, within 10 s |
| `rw/alive` | 1 | machine | the time, every 10 s: a supervisor can restart a machine that hangs |
| `rw/end` | 1 | machine | last in a shutdown: `reboot`, `poweroff` or `halt`. Without it, the machine did not shut down |
| `rw/version` | 2 | machine | the version of the seed that the image takes |
| `rw/ssh-host-keys` | 2 | machine | the public SSH host keys, one on each line, before sshd starts |
| `rw/problems` | 2 | machine | one line for each file of the seed that the machine did not take, with the reason. No file: no problem |

The host keys as a `known_hosts` file, for a login that trusts nothing else:

```sh
sed 's/^/[127.0.0.1]:2022 /' seed/rw/ssh-host-keys >known_hosts
ssh -p 2022 -o StrictHostKeyChecking=yes -o UserKnownHostsFile=known_hosts agent@127.0.0.1
```

Do not read the disk of a machine that runs: ext4 has parts of its data only in
the memory of the guest, and the checksums on the disk do not fit then.

## What the host can call, as root through SSH

* `podos-vm-firstboot keys`, keys on its input: adds them now.
* `systemctl start podos-vm-tailnet`: does `rw/ts-key` and `rw/tailnet-ip` now.
* `mount -t hostfs -o /DIRECTORY none PLACE`: a directory that came later.

`colab-firstboot` and `colab-tailnet.service` are the same. For each name
`PREFIX-firstboot` in `/usr/local/sbin`, the word `PREFIX.seed=` and the unit
`PREFIX-tailnet` exist too. `vm/boot/guest.sh` checks each set.
