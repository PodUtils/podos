// SPDX-License-Identifier: 0BSD
// Compare a fresh base machine with the same machine using the x86 layers.
import { createHash } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { Machine } from "../../lib/machine.mjs";
import { promptClock } from "../../lib/prompt.mjs";
import { checkInstalled } from "./feature.mjs";

const args = process.argv.slice(2);
const host = args[0] === "--host" ? args.splice(0, 2)[1] : "node";
const [src, bundle, image, fixtures, feature, selection] = args;
const base = feature === "--base";
if (!["node", "chromium"].includes(host) || args.length !== (base ? 5 : 6))
    throw Error("usage: layers.mjs [--host node|chromium] SDK KERNEL IMAGE.erofs TRIAL.ext4 {FEATURE.erofs SELECTION.erofs|--base}");
const machine = JSON.parse(readFileSync(image.replace(/\.erofs$/, ".json")));
if (createHash("sha256").update(readFileSync(image)).digest("hex") !== machine.root.sha256)
    throw Error("the root image differs from its descriptor");

async function nodeGuest() {
    const sdk = await import(resolve(src, "js/node.ts"));
    const kernel = readFileSync(bundle);
    const dir = mkdtempSync(join(tmpdir(), "x86-layers-"));
    const ro = file => ({ kind: "file", path: resolve(file), readOnly: true });
    let vm;
    async function close() {
        try {
            if (vm) { vm.stop({ reason: "test complete" }); await vm.exited; }
        } finally { rmSync(dir, { recursive: true, force: true }); }
    }
    try {
        const disk = join(dir, "data.img");
        await sdk.createImageFromKwsparse(disk, sdk.bundledBoot(await WebAssembly.compile(kernel)).datadisk);
        const clock = promptClock(performance.now(), s => vm.write(s));
        const decoder = new TextDecoder();
        const layers = base ? [] : [ro(feature), ro(selection)];
        vm = await sdk.createKernel({ worker: true, kernel, distro: ro(image),
            disks: [{ kind: "file", path: disk }, ...layers, ro(fixtures)],
            cmdline: machine.cmdline, cpus: 1, memoryMiB: 512,
            onOutput(bytes) { clock.see(decoder.decode(bytes, { stream: true })); } });
        return { close, async exec(cmd, args, options) {
            const r = await vm.exec(cmd, args, options);
            return { code: r.exitCode, signal: r.signal, out: r.stdout, err: r.stderr };
        } };
    } catch (e) { await close(); throw e; }
}

const start = performance.now();
const guest = host === "node" ? await nodeGuest() :
    await (await import("./browser.mjs")).browserGuest({ src, bundle, image, fixtures,
        feature: base ? undefined : feature, selection, machine });
try {
    const m = new Machine({ machine }, {}, guest);
    await m.mustOp("ready");
    const readyMs = Math.round(performance.now() - start);
    const mem = await m.must("awk '/^MemTotal:/ {t=$2} /^MemAvailable:/ {a=$2} END {if (!a || t<a) exit 1; print t-a}' /proc/meminfo");
    await m.must("mkdir -p /mnt/trial && mount -o ro /dev/disk/by-label/x86trial /mnt/trial");
    const gzip = await m.must(`set -e
        /mnt/trial/arm/usr/bin/time -f '%e %M' -o /tmp/arm-time /mnt/trial/arm/usr/bin/gzip -nc /mnt/trial/input >/tmp/arm.gz
        echo "d5f223d425daed95222ef77f16fa0b78b0be14506f193b9d2cf7a0d037052699  /tmp/arm.gz" | sha256sum -c --status
        cat /tmp/arm-time`);
    console.log(JSON.stringify({ host, base, readyMs, usedKiB: Number(mem), armGzip: gzip }));
    if (base) {
        await m.must(`set -eu
            test ! -e /usr/bin/box64
            test ! -e /proc/sys/fs/binfmt_misc/box64
            test -x /mnt/trial/loop-x86_64
            code=0
            LC_ALL=C /mnt/trial/loop-x86_64 2>/tmp/exec-error || code=$?
            test "$code" -eq 126 && grep -Fq 'Exec format error' /tmp/exec-error`, { user: "@USER@" });
        console.log("pass  the base runs arm64 gzip and rejects the x86-64 loop");
    } else {
        await m.must(`set -e
            grep -q '^debian-x86-' /usr/lib/kw-layer/id-85
            grep -q '^debian-x86-' /usr/lib/kw-layer/id-99
            audit=$(dpkg --audit)
            test -z "$audit"
            apt-get check`);
        await checkInstalled(m);
    }
} finally { await guest.close(); }
