// SPDX-License-Identifier: 0BSD
// The restore ABI of a stored machine: one id for what must be the same on
// the host for a snapshot to start: the kernel bundle, the state that the SDK
// keeps of its devices, and the set of devices. A host stores the id with
// each snapshot, and boots cold from the disk when its own id is another one.
// Memory size, CPU count and the generation of the disks are values that a
// host compares one by one; they are not in the id.
//
//   restoreAbi({ kernel, sdkState, devices })
//     kernel    the SHA-256 of the bundle (kernel variant and memory width)
//     sdkState  sdkState(DIR) of the SDK that the host is built from. A page
//               has no sources: compute it in the build of the page
//     devices   the names of the devices, as the keys of `devices` in a
//               snapshot of the SDK: deviceSet(snapshot)
//
//   node images/web/restore-abi.mjs SDK-DIR     print sdkState of an SDK

const hex = async (text) => [...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text)))].map((b) => b.toString(16).padStart(2, "0")).join("");

export async function restoreAbi({ kernel, sdkState, devices }) {
	if (!/^[0-9a-f]{64}$/.test(kernel) || !sdkState) throw new Error("restoreAbi: a SHA-256 of the kernel and the state id of the SDK");
	return (await hex(["podos-restore-1", kernel, sdkState, ...[...new Set(devices)].sort()].join("\n"))).slice(0, 32);
}

/** The devices of a decoded snapshot. */
export const deviceSet = (snapshot) => Object.keys(snapshot.devices ?? {}).filter((k) => snapshot.devices[k] !== undefined).sort();

/**
 * An id of the state that an SDK stores: the declarations of each type that
 * is a part of a snapshot (NAMESnapshot and DiskSnapshotState in js/core),
 * with no comments and no spaces. It changes when a field changes, and stays
 * for a change of code or of a comment.
 */
export async function sdkState(dir) {
	const { readdirSync, readFileSync } = await import("node:fs");
	const { join } = await import("node:path");
	const types = [];
	for (const f of readdirSync(join(dir, "js/core")).filter((n) => n.endsWith(".ts")).sort()) {
		const text = readFileSync(join(dir, "js/core", f), "utf8").replace(/\/\*[^]*?\*\//g, "").replace(/^\s*\/\/.*$/gm, "");
		for (const m of text.matchAll(/^export interface (\w*Snapshots?|DiskSnapshotState)\b[^]*?^\}/gm)) types.push(m[0].replace(/\s+/g, " "));
	}
	if (types.length < 10) throw new Error(`restore-abi: only ${types.length} types of a snapshot in ${dir}`);
	return (await hex(types.sort().join("\n"))).slice(0, 16);
}

if (typeof process !== "undefined" && process.argv?.[1]?.endsWith("restore-abi.mjs")) {
	if (process.argv.length !== 3) { console.error("usage: restore-abi.mjs SDK-DIR"); process.exit(64); }
	console.log(await sdkState(process.argv[2]));
}
