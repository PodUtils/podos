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
        apt-get check
        audit=$(dpkg --audit) && test -z "$audit"`);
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
    const user = { user: "@USER@" };
    await m.must(`set -eu
        cd "@HOME@"
        mkdir "x86 trial tools"
        cd "x86 trial tools"
        cp /mnt/trial/loop-x86_64 /mnt/trial/amd64/usr/bin/{gzip,rar} /mnt/trial/input .
        cp -R /mnt/trial/linked .`, user);
    await m.must("umount /mnt/trial && ! mountpoint -q /mnt/trial");
    await m.must(`set -eu -o pipefail
        trap 'echo "x86 check failed on guest shell line $LINENO" >&2' ERR
        cd "@HOME@/x86 trial tools"
        test "$(id -u)" -eq @UID@
        code=0
        ./loop-x86_64 || code=$?
        test "$code" -eq 42
        ./gzip -nc input >input.gz
        gzip -dc input.gz | cmp - input

        cp gzip 'tool copy'
        chmod 644 input 'tool copy'
        touch -d @1000000000 input 'tool copy'
        export LC_ALL=C TZ=UTC
        ./rar a -cfg- -idq -ep -m1 -mt1 -ts- sample.rar input 'tool copy'
        echo "d6d766c9c814cfc42a24f73d6ffcdebab281a4d3c2465c7d33574f7e4b32ec5c  sample.rar" | sha256sum -c --status
        ./rar p -inul sample.rar input | cmp - input
        ./rar p -inul sample.rar 'tool copy' | cmp - 'tool copy'
        head -c 32768 sample.rar >incomplete.rar
        code=0
        ./rar t -cfg- -idq incomplete.rar >damage.log 2>&1 || code=$?
        test "$code" -eq 3

        code=0
        ./linked/probe || code=$?
        test "$code" -eq 42
        cp linked/probe .
        code=0
        BOX64_LOG=1 ./probe >diagnostic 2>&1 || code=$?
        test "$code" -eq 255
        grep -Fq libtrial.so diagnostic || { cat diagnostic; exit 1; }
        code=0
        BOX64_LD_LIBRARY_PATH=./linked box64 ./probe || code=$?
        test "$code" -eq 42`, user);
    console.log("pass  login user, fixture disk unmounted, loop, gzip, native RAR bytes, damaged archive and library recovery");
}

export async function checkAppImages(m) {
    await m.must(mountDisk);
    await m.must("dpkg -i /mnt/trial/appimages/*.deb && apt-get check");
    const user = { user: "@USER@" };
    await m.must(`set -e
        cd "@HOME@"
        mkdir "appimage trial"
        cd "appimage trial"
        cp /mnt/trial/appimages/{*.appimage,edit.sh} /mnt/trial/arm/usr/bin/time .`, user);
    await m.must("umount /mnt/trial && ! mountpoint -q /mnt/trial");
    console.log(await m.must('cd "@HOME@/appimage trial" && bash edit.sh', { ...user, timeout: 650000 }));
}
