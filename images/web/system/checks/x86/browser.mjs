// SPDX-License-Identifier: 0BSD
import { chromium } from "playwright-core";
import { serve } from "../../lib/server.mjs";

// Boot the supplied EROFS devices over HTTP in the same SDK as the page.
export async function browserGuest({ src, bundle, image, fixtures, feature, selection, machine }) {
    const files = { "/kernel.wasm": bundle, "/root.erofs": image, "/fixtures.ext4": fixtures };
    const disks = [];
    if (feature) {
        files["/feature.erofs"] = feature;
        files["/selection.erofs"] = selection;
        disks.push("/feature.erofs", "/selection.erofs");
    }
    disks.push("/fixtures.ext4");
    const server = await serve(src, files);
    let browser;
    async function close() {
        try { await browser?.close(); } finally { server.close(); }
    }
    try {
        browser = await chromium.launch({ executablePath: process.env.CHROMIUM, chromiumSandbox: true });
        const page = await browser.newPage();
        await page.goto(server.url);
        await page.evaluate(async ({ disks, cmdline, digest }) => {
            const sdk = await import("/js/web.ts");
            const { promptClock } = await import("/prompt.mjs");
            const clock = promptClock(performance.now(), s => vm.write(s));
            const decoder = new TextDecoder();
            const vm = await sdk.createKernel({
                worker: true, kernel: "/kernel.wasm", cmdline, memoryMiB: 512, cpus: 1,
                distro: { kind: "http", url: "/root.erofs", sha256: digest },
                disks: [{ kind: "data", template: "bundled", backend: "opfs", name: "x86" },
                    ...disks.map(url => ({ kind: "http", url, readOnly: true }))],
                onOutput(bytes) { clock.see(decoder.decode(bytes, { stream: true })); },
            });
            globalThis.layerGuest = vm;
        }, { disks, cmdline: machine.cmdline, digest: machine.root.sha256 });
        return {
            exec: (cmd, args, options) => page.evaluate(async ([cmd, args, options]) => {
                const r = await globalThis.layerGuest.exec(cmd, args, options);
                return { code: r.exitCode, signal: r.signal, out: r.stdout, err: r.stderr };
            }, [cmd, args, options]),
            close,
        };
    } catch (e) { await close(); throw e; }
}
