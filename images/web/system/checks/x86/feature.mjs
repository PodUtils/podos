// SPDX-License-Identifier: 0BSD
import { readFileSync } from "node:fs";

const mountDisk = "mkdir -p /mnt/trial && mount -o ro /dev/disk/by-label/x86trial /mnt/trial";
const recipe = new URL("../../../../systems/features/x86/packages.debian", import.meta.url);

export async function featureCheck(m) {
    await m.must(mountDisk);
    const packages = readFileSync(recipe, "utf8").trim().split(/\s+/);
    if (!packages.every(p => /^[a-z0-9.+-]+$/.test(p))) throw Error("invalid package name");
    await m.must(`set -e
        printf 'deb [trusted=yes] file:/mnt/trial/packages ./\\n' >/tmp/x86.list
        opts=(-o Dir::Etc::sourcelist=/tmp/x86.list -o Dir::Etc::sourceparts=- -o Dir::State::lists=/tmp/x86-lists -o APT::Sandbox::User=root)
        mkdir -p /tmp/x86-lists/partial
        apt-get "\${opts[@]}" update > /tmp/x86-install.log 2>&1 &&
            apt-get "\${opts[@]}" --no-install-recommends -y install ${packages.join(" ")} >> /tmp/x86-install.log 2>&1 ||
            { cat /tmp/x86-install.log; exit 1; }
        for p in ${packages.join(" ")}; do
            test "$(dpkg-query -W -f='\${db:Status-Status}' "$p")" = installed
        done
        apt-get check && test -z "$(dpkg --audit)"`);
    await m.mustOp("stop");
    if (await m.port.exited(90000) !== "halt") throw Error("guest did not halt");
    const cold = await m.again();
    await cold.mustOp("ready");
    await cold.must(mountDisk);
    await checkInstalled(cold);
}

export async function checkInstalled(m) {
    const rule = await m.must("cat /proc/sys/fs/binfmt_misc/box64");
    if (!rule.startsWith("enabled\ninterpreter /usr/bin/box64\n")) throw Error(rule);
    await m.must(`set -eu -o pipefail
        trap 'echo "x86 check failed on guest shell line $LINENO" >&2' ERR
        cd "$(mktemp -d)"
        test "$(id -u)" -ne 0
        code=0
        /mnt/trial/loop-x86_64 || code=$?
        test "$code" -eq 42
        /mnt/trial/amd64/usr/bin/gzip -nc /mnt/trial/input >input.gz
        gzip -dc input.gz | cmp - /mnt/trial/input
        /mnt/trial/amd64/usr/bin/rar a -idq -ep -m1 input.rar /mnt/trial/input
        /mnt/trial/amd64/usr/bin/rar p -inul input.rar input | cmp - /mnt/trial/input
        code=0
        /mnt/trial/linked/probe || code=$?
        test "$code" -eq 42
        cp /mnt/trial/linked/probe ./probe
        code=0
        BOX64_LOG=1 ./probe >diagnostic 2>&1 || code=$?
        test "$code" -ne 0 && test "$code" -ne 42 || exit 1
        grep -Fq libtrial.so diagnostic || { cat diagnostic; exit 1; }`, { user: "@USER@" });
    console.log("pass  Box64 registration and direct execution as the login user (loop, gzip, RAR, private library and missing library)");
}
