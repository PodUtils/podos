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

Use the kernel bundle, the Debian image, its machine JSON and a matching SDK.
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

The fixture builder uses the apt package versions and SHA-256 values from
the image. It copies three arm64 images by manifest digest. The guest loads
the archives from a read-only disk. The check runs hello-world, builds a new
nginx page, and reads the page on a published port. It matches the guest PID
of a sleeping container to the job list and checks that it leaves after stop.
A Compose client writes
to Redis by service name. Redis uses a named volume with appendfsync set to
always. The check reads the page and the key after park and restore. It also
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

Both builds ran on a shared machine. The timing ranges overlap. These
measurements give the joint cost of the three groups. They do not assign
a size or a time to a single option.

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
