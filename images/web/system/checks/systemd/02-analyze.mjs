// SPDX-License-Identifier: 0BSD
// Check 2: systemd-analyze works on the running system.
export default {
	title: "systemd-analyze: time, blame, verify, security",
	async run({ t, shared }) {
		const m = await shared();
		const time = await m.sh("systemd-analyze time");
		t.ok("time", time.ok && /graphical\.target|multi-user\.target|Startup finished/.test(time.out), time.err || time.out);
		t.info("time", time.out.split("\n")[0]);
		const blame = await m.sh("systemd-analyze blame --no-pager");
		t.ok("blame lists the units", blame.ok && blame.out.split("\n").length > 10, blame.err || blame.out);
		t.info("the slowest units", blame.out.split("\n").slice(0, 6).map((l) => l.trim()).join("; "));
		const chain = await m.sh("systemd-analyze critical-chain --no-pager multi-user.target");
		t.ok("critical-chain", chain.ok && chain.out.includes("multi-user.target"), chain.err);
		const verify = await m.sh("systemd-analyze verify --man=no default.target 2>&1", { timeout: 300000 });
		t.ok("verify default.target finds no ordering cycle and no error", verify.ok && !/ordering cycle/.test(verify.out), verify.out);
		const sec = await m.sh("systemd-analyze security --no-pager systemd-resolved.service");
		const score = /exposure level.*?: ([\d.]+)/.exec(sec.out)?.[1];
		t.ok("security gives an exposure level for a hardened unit", sec.ok && Number(score) < 5, sec.err || sec.out.slice(-300));
		t.info("systemd-resolved", `exposure ${score}`);
	},
};
