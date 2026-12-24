// SPDX-License-Identifier: 0BSD
import { createHash } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { featureCheck } from "./feature.mjs";
import { Machine } from "../../lib/machine.mjs";

const [platform, src, bundle, image, packages, mode = "compare"] = process.argv.slice(2);
if (!["node", "chromium"].includes(platform) || !packages || !["feature", "compare"].includes(mode)) {
    throw Error("usage: trial.mjs node|chromium SDK KERNEL IMAGE.erofs TRIAL.ext4 [compare|feature]");
}
const machine = JSON.parse(readFileSync(image.replace(/\.erofs$/, ".json")));
const imageSha256 = createHash("sha256").update(readFileSync(image)).digest("hex");
if (imageSha256 !== machine.root.sha256) throw Error("the root image differs from its descriptor");
const workdir = mkdtempSync(path.join(tmpdir(), "x86-"));
const cfg = { src, bundle, image, packages: path.resolve(packages), workdir, machine,
    cmdline: machine.cmdline, mem: 512, cpus: 1, imageSha256 };
const { [platform + "Host"]: makeHost } = await import(`../../lib/${platform}.mjs`);
const d = "/mnt/trial", arm = d + "/arm/usr/bin", root = d + "/amd64";
const translators = {
    arm: "",
    box: `env BOX64_NOBANNER=1 BOX64_LD_LIBRARY_PATH=${root}/usr/lib/x86_64-linux-gnu ${arm}/box64`,
    interpreter: `env BOX64_NOBANNER=1 BOX64_DYNAREC=0 BOX64_LD_LIBRARY_PATH=${root}/usr/lib/x86_64-linux-gnu ${arm}/box64`,
    fex: `env FEX_ROOTFS=${root} /usr/bin/FEX`,
    qemu: `${arm}/qemu-x86_64 -L ${root}`,
};
let host;
try {
    host = await makeHost(cfg);
    host.machine = machine;
    const m = await Machine.start(host, { disk: "trial", packages: true, net: false });
    const state = await m.booted();
    console.log(host.name, state);
    if (state !== "running") throw Error("guest boot failed");
    if (mode === "feature") await featureCheck(m);
    else await compare(m);
} finally {
    try { await host?.close(); } finally { rmSync(workdir, { recursive: true, force: true }); }
}

// The Node port keeps a halt timer after the guest has exited.
await new Promise(resolve => process.stdout.write("", resolve));
process.exit(0);

async function compare(m) {
    await m.must(`mkdir -p ${d} && mount -o ro /dev/disk/by-label/x86trial ${d} &&
        cp ${arm}/FEX ${arm}/FEXServer /usr/bin/`);
    console.log(await m.must("uname -m; getconf PAGESIZE; grep -w binfmt_misc /proc/filesystems || true; head -20 /proc/cpuinfo"));
    let failed = false;
    for (const [name, command] of Object.entries(translators)) {
        const native = name === "arm";
        const cases = [
            ["loop", `${command} ${d}/loop-${native ? "aarch64" : "x86_64"}`, 42],
            ["gzip", `${command} ${native ? arm : root + "/usr/bin"}/gzip -nc ${d}/input`, 0],
        ];
        if (!native) {
            cases.push(["rar", `${command} ${root}/usr/bin/rar a -idq -ep -m1 /tmp/sample.rar ${d}/input`, 0]);
        }
        const verify = {
            loop: "exit 0",
            gzip: `gzip -dc /tmp/output | cmp - ${d}/input &&
                echo "d5f223d425daed95222ef77f16fa0b78b0be14506f193b9d2cf7a0d037052699  /tmp/output" | sha256sum -c`,
            rar: `timeout -k 2 30 ${command} ${root}/usr/bin/rar p -inul /tmp/sample.rar input | cmp - ${d}/input`,
        };
        for (const [job, invocation, expected] of cases) {
            const script = `set -o pipefail
                rm -f /tmp/sample.rar /tmp/output /tmp/timing
                timeout -k 2 30 ${arm}/time -o /tmp/timing -f '%e %M' ${invocation} >/tmp/output
                code=$?
                grep -Ex '[0-9]+[.][0-9]+ [1-9][0-9]*' /tmp/timing || exit 1
                if [ "$code" -ne ${expected} ]; then head -c 240 /tmp/output; exit 1; fi
                ${verify[job]}`;
            const r = await m.sh(script, { timeout: 85000 });
            console.log(JSON.stringify({ name, job, pass: r.ok, out: r.out, err: r.err }));
            if (!r.ok) failed = true;
        }
    }
    await m.must(`cp ${d}/linked/probe /tmp/probe`);
    for (const [name, command] of Object.entries(translators)) {
        if (name === "arm") continue;
        const r = await m.sh(`export BOX64_LOG=1
            timeout -k 2 30 ${command} ${d}/linked/probe >/tmp/positive 2>&1
            good=$?
            timeout -k 2 30 ${command} /tmp/probe >/tmp/negative 2>&1
            bad=$?
            echo "with library $good, without library $bad"
            grep -F libtrial.so /tmp/negative | tail -2
            test "$good" = 42 && test "$bad" = ${["box", "interpreter"].includes(name) ? 255 : 127} &&
                grep -Fq libtrial.so /tmp/negative`, { timeout: 75000 });
        console.log(JSON.stringify({ name, job: "private library", pass: r.ok, out: r.out, err: r.err }));
        if (!r.ok) failed = true;
    }
    if (failed) throw Error("a translator or control failed");
}
