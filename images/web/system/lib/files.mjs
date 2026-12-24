// SPDX-License-Identifier: 0BSD
// The files of a golden snapshot, from its NAME.json (images/web/golden.mjs).
import { readFileSync } from "node:fs";
import path from "node:path";

export function goldenFiles(file) {
	const about = JSON.parse(readFileSync(file, "utf8")), dir = path.dirname(path.resolve(file));
	return { about, snapshot: path.join(dir, about.snapshot), disk: path.join(dir, about.disk) };
}
