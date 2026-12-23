// SPDX-License-Identifier: 0BSD
// Boot the feature and selection layers with a fresh data disk.
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { Machine } from "../../lib/machine.mjs";
import { checkInstalled } from "./feature.mjs";

const [src, bundle, image, fixtures, feature, selection] = process.argv.slice(2);
if (!selection) throw Error("usage: layers.mjs SDK KERNEL IMAGE.erofs TRIAL.ext4 FEATURE.erofs SELECTION.erofs");
const sdk = await import(resolve(src, "js/node.ts"));
const kernel = readFileSync(bundle);
const machine = JSON.parse(readFileSync(image.replace(/\.erofs$/, ".json")));
const dir = mkdtempSync(join(tmpdir(), "x86-layers-"));
const ro = file => ({ kind: "file", path: resolve(file), readOnly: true });
let vm;
try {
    const disk = join(dir, "data.img");
    await sdk.createImageFromKwsparse(disk, sdk.bundledBoot(await WebAssembly.compile(kernel)).datadisk);
    const decoder = new TextDecoder();
    let output = "";
    vm = await sdk.createKernel({ worker: true, kernel, distro: ro(image),
        disks: [{ kind: "file", path: disk }, ro(feature), ro(selection), ro(fixtures)],
        cmdline: machine.cmdline, cpus: 1, memoryMiB: 512,
        onOutput(bytes) {
            const chunk = decoder.decode(bytes, { stream: true });
            output = (output + chunk).slice(-4096);
            if (chunk.includes("\x1b[6n")) vm.write("\x1b[40;120R");
        } });
    const m = new Machine({ machine }, {}, {
        console: () => output,
        async exec(cmd, args, options) {
            const r = await vm.exec(cmd, args, options);
            return { code: r.exitCode, signal: r.signal, out: r.stdout, err: r.stderr };
        },
    });
    await m.mustOp("ready");
    await m.must(`set -e
        grep -q '^debian-x86-' /usr/lib/kw-layer/id-85
        grep -q '^debian-x86-' /usr/lib/kw-layer/id-99
        test -z "$(dpkg --audit)"
        apt-get check
        mkdir -p /mnt/trial
        mount -o ro /dev/disk/by-label/x86trial /mnt/trial`);
    await checkInstalled(m);
} finally {
    if (vm) { vm.stop({ reason: "test complete" }); await vm.exited; }
    rmSync(dir, { recursive: true, force: true });
}
