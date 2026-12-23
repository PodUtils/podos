# Debian containers

Select `containers` for Podman and the Docker CLI. The CLI uses the Podman API.
Each account has its own socket, images and containers. The API service starts
on its first request. The automatic image update timer is disabled.

Select `docker` for Docker Engine, Buildx and Compose. The system socket starts
the system engine. To start the engine for the login user, run:

```sh
systemctl --user start docker.service
docker info
```

Use `docker context show` to see the selected socket context. Use
`docker compose up -d` in a directory with a Compose file. The guest uses the
persistent data disk for engine storage. The rootless Docker service puts its
data in `/data/lib/user-containers/docker`.

## Offline system check

Use the kernel bundle, a Debian or Ubuntu image, its machine JSON and a matching SDK.
The SDK for a kernel with code packs must implement its pack imports.
Set `SRC`, `BUNDLE`, and `IMAGE` to those inputs. Node 24, curl, skopeo,
dpkg-scanpackages and mkfs.ext4 must be available on the build host.

```sh
checks=images/web/system/checks/containers
node "$checks/disk.mjs" "$SRC" "$BUNDLE" "$IMAGE" fixtures.ext4
for feature in containers docker; do
    for account in root user; do
        node "$checks/run.mjs" "$SRC" "$BUNDLE" "$IMAGE" fixtures.ext4 "$feature" "$account" node || exit 1
    done
done
```

Set `CHROMIUM` to the browser executable and replace the last argument with
`chromium` for a browser run. Each case installs the feature packages and
applies the feature hook in a fresh guest. Use the release image builder for
the EROFS selection. The offline check does not build that selection.

The fixture builder uses the package list for the selected system. It reads
apt versions and SHA-256 values from that image. If the current mirror no
longer has a package, it checks the distribution archive for the same file. It copies three arm64 images by manifest digest. The guest loads
the archives from a read-only disk. The check runs hello-world, builds a new
nginx page, and reads the page on a published port. It matches the guest PID
of a sleeping container to the job list and checks that it leaves after stop.
A Compose client writes
to Redis by service name. Redis uses a named volume with appendfsync set to
always. The check reads the page and the key after a live save. It writes a new
value, parks the guest and reads that value after restore. It also
checks a new write across each cold boot and abrupt kill.

## Kernel requirements

| Guest function | Kernel options |
| --- | --- |
| Rootless accounts and isolation | USER_NS, PID_NS, NET_NS, CGROUPS, SECCOMP_FILTER |
| Layer and volume storage | OVERLAY_FS, EXT4_FS, POSIX ACLs and extended attributes |
| Podman published ports with netavark | VETH, BRIDGE, NF_TABLES, NFT_NAT, NFT_MASQ, NFT_FIB, NFT_FIB_INET, NFT_FIB_IPV4, NFT_FIB_IPV6 |
| Docker port and forwarding rules | IP_NF_RAW, IP6_NF_IPTABLES, IP6_NF_FILTER, IP6_NF_NAT |
| Swarm and service routing | IP_VS, VXLAN, NETFILTER_XT_MATCH_STATISTIC |
| Additional network drivers | MACVLAN, IPVLAN, WIREGUARD |
| Guest TCP configuration | SYN_COOKIES |
| Weighted block I/O | IOSCHED_BFQ, BFQ_GROUP_IOSCHED |

The unkernel fragment supplies these options. The option groups and previous
measurements are in `kernels/unkernel/OPTIONS.md`. Landlock is in the supplied
kernel configuration. The engine check does not require AppArmor or io_uring.

### Measured kernel cost

The comparison used the same source and one-CPU configuration for both
builds. It changed the `containers`, `netdev` and `bfq` groups together.
The times below end at the first answered command in the base initramfs.
Each median uses five boots, alternating between the two builds.

| Measurement | Groups off | Groups on | Change |
| --- | ---: | ---: | ---: |
| 32-bit kernel module, bytes | 11,647,017 | 12,717,430 | +1,070,413 |
| Module with `gzip -n -9`, bytes | 3,860,236 | 4,206,199 | +345,963 |
| Median to first command, ms | 802 | 810 | +8 |
| Range to first command, ms | 705–841 | 761–1,016 | |

Both builds ran on a shared machine. The timing ranges overlap.

### Cost of each requested kernel change

Start with the groups-off module above. Each row adds the named options
to the previous row. Each pair gives the measurement before and after
the change. Sizes are in bytes.

For each pair, boot the previous and changed module alternately three
times each. Both use the same initramfs, one CPU and 512 MiB of memory.
The time column gives the median milliseconds to the first answered
command in each set of three boots. Host load varied between pairs.

| Added option | Consumer | Raw bytes | Gzip bytes | First command, ms |
| --- | --- | ---: | ---: | ---: |
| NFT_FIB_IPV4 | Podman IPv4 port rules | 11,647,017 → 11,649,975 | 3,860,236 → 3,861,701 | 421 → 451 |
| NFT_FIB_IPV6 | Podman IPv6 port rules | 11,649,975 → 11,653,234 | 3,861,701 → 3,861,108 | 666 → 784 |
| NFT_FIB_INET | Podman rules for both address families | 11,653,234 → 11,653,659 | 3,861,108 → 3,860,812 | 415 → 401 |
| IP_NF_RAW | Docker IPv4 raw table | 11,653,659 → 11,654,390 | 3,860,812 → 3,861,031 | 638 → 474 |
| IP6_NF_IPTABLES | Docker IPv6 legacy tables | 11,654,390 → 11,659,996 | 3,861,031 → 3,863,505 | 504 → 586 |
| IP6_NF_FILTER | Docker IPv6 filtering | 11,659,996 → 11,659,996 | 3,863,505 → 3,863,502 | 458 → 452 |
| IP6_NF_NAT | Docker IPv6 address translation | 11,659,996 → 11,661,225 | 3,863,502 → 3,865,013 | 671 → 745 |
| NETFILTER_XT_MATCH_STATISTIC | kube-proxy endpoint selection | 11,661,225 → 11,661,750 | 3,865,013 → 3,865,140 | 636 → 569 |
| IP_VS and transport and scheduler options | Swarm and kube-proxy service routing | 11,661,750 → 11,808,968 | 3,865,140 → 3,917,611 | 667 → 564 |
| VXLAN | Swarm overlay networks | 11,808,968 → 11,917,984 | 3,917,611 → 3,958,573 | 644 → 632 |
| MACVLAN | Container links with distinct MAC addresses | 11,917,984 → 11,939,028 | 3,958,573 → 3,967,157 | 918 → 789 |
| IPVLAN | Container links that share a MAC address | 11,939,028 → 11,967,025 | 3,967,157 → 3,976,118 | 506 → 443 |
| WIREGUARD | WireGuard tunnels in a guest | 11,967,025 → 12,043,416 | 3,976,118 → 4,002,257 | 349 → 365 |
| SYN_COOKIES | Guest TCP sysctl | 12,043,416 → 12,054,801 | 4,002,257 → 4,009,103 | 655 → 699 |
| IOSCHED_BFQ and BFQ_GROUP_IOSCHED | Weighted container block I/O | 12,054,801 → 12,115,836 | 4,009,103 → 4,030,356 | 665 → 701 |
| INET_DIAG_DESTROY | Closing stale connections after restore | 12,115,836 → 12,116,022 | 4,030,356 → 4,030,380 | 678 → 694 |

Kconfig selects `NFT_FIB` with `NFT_FIB_IPV4`. The ip6tables step
enables both `IP6_NF_IPTABLES` and `IP6_NF_IPTABLES_LEGACY`. It also
selects `IP6_NF_FILTER`. Those two builds have identical configurations
and raw sizes. Their module contents differ by 48 bytes and their gzip
sizes by three bytes. Small gzip changes include this build variation.
The IPVS row includes IPv6, TCP, UDP, connection tracking and the RR,
WRR, LC and SH schedulers. The series measures these requested changes.
The full group build also includes other options from the fragment.

Measure each module with `stat -c %s MODULE` and
`gzip -n -9 <MODULE | wc -c`. Run the boot probe from the repository:

```sh
node kernels/unkernel/smoke/boot.mjs "$SRC" "$MODULE" --initrd "$SRC/vendor/build/initramfs/base.cpio"
```

## Published ports

Run `/usr/lib/podos/guest --limit 30 container-ports` as root in the
Debian guest. A successful response has `ok: true` and a `ports` array.
An empty array means the query found no published ports. On failure,
check the fault in the response and retry discovery.

Each record gives the engine, the account UID, the guest address and
port, the transport protocol, and the port inside the container. For
example, rootless Podman published nginx with this record:

```json
{"engine":"podman","uid":1000,"address":"0.0.0.0","port":18081,"protocol":"tcp","containerPort":80}
```

Docker can report two records for one port when both IP families bind it.
The guest checks for engine processes before it calls the native CLI.
Podman can publish a port through NAT without a guest listening socket.

## Layer size and first pull

On the Debian 13.8 arm64 base, the zstd EROFS layers had these sizes.
Each total includes the feature and the package database selection layer.
Rootless Podman and rootful Docker used the compressed layers for the
workload above, including the check after an abrupt kill.

| Feature | Feature bytes | Selection bytes | Total bytes |
| --- | ---: | ---: | ---: |
| Podman with Docker CLI | 80,920,576 | 73,728 | 80,994,304 |
| Docker Engine | 120,119,296 | 126,976 | 120,246,272 |

The first pull used a guest-local registry and a fresh data disk in a
one-CPU Node guest. The image had one 104,889,745-byte compressed layer.
Each engine checked the same manifest digest. Elapsed time covers the
pull command. Disk growth is the difference in used bytes from
`df -B1 --output=used /data` after `sync` before and after the pull.

| Engine | Account | Elapsed, ms | Disk growth, bytes |
| --- | --- | ---: | ---: |
| Podman | root | 8,191 | 105,259,008 |
| Podman | login user | 7,526 | 104,976,384 |
| Docker | root | 5,088 | 105,000,960 |
| Docker | login user | 4,967 | 105,000,960 |

Each row is one observation on the shared host. For rootless Docker,
the test started the registry in the daemon's network namespace so that
its loopback address reached the registry. These times exclude transfer
from an external registry.

## Offline Arch and Alpine packages

The native fixture builder takes a local copy of the distribution mirror.
Keep the official repository indexes from the package lock date. Keep the
arm64 packages for both features and their dependencies. Use the same paths
as in the distribution's `features.lock`. For Arch, include each archive's
detached signature and the core, extra and alarm databases. For Alpine,
include the main and community arm64 indexes. The builder checks each
package against the lock before adding it to the disk.

```sh
python3 -I images/web/system/checks/containers/native-disk.py arch "$ARCH_MIRROR_DIR" arch.ext4
python3 -I images/web/system/checks/containers/native-disk.py alpine "$ALPINE_MIRROR_DIR" alpine.ext4
```

Each disk includes the same arm64 workload images as the Debian check.
The Arch disk also contains the pinned rootless launcher for Docker.

## Start Docker Engine

On Debian, Ubuntu and Arch, the system socket starts the root engine on
the first request. For the login account, run `systemctl --user start
docker.service` before the first Docker command after a cold boot.

On Alpine, run `sudo rc-service docker-user start` as the login user,
then run `docker info`. For the root engine, run `rc-service docker
start` as root. Use the corresponding OpenRC service to stop the engine.
Neither engine is in the boot runlevel. The two Docker contexts use
separate Unix sockets and separate stores on the persistent disk.
