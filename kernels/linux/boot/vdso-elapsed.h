// SPDX-License-Identifier: 0BSD
#ifndef PODOS_VDSO_ELAPSED_H
#define PODOS_VDSO_ELAPSED_H

#define VDSO_SLEEP_NS 500000000LL
#define VDSO_TOL_NS 1000000LL

/* System-call times on each side of one vDSO time (all CLOCK_MONOTONIC). */
struct vdso_window {
	long long before, vdso, after;
};

enum vdso_elapsed { VDSO_AGREES, VDSO_INVALID, VDSO_SHORT, VDSO_DRIFT, VDSO_UNCERTAIN };

static inline enum vdso_elapsed vdso_elapsed_check(struct vdso_window s, struct vdso_window e)
{
	long long d, lo, hi;
	if (s.before < 0 || s.after < s.before || s.vdso < 0 ||
	    e.before < s.after || e.after < e.before || e.vdso < s.vdso)
		return VDSO_INVALID;
	d = e.vdso - s.vdso;
	lo = e.before - s.after;
	hi = e.after - s.before;
	if (d < VDSO_SLEEP_NS || hi < VDSO_SLEEP_NS)
		return VDSO_SHORT;
	/* The true system-call elapsed time at the two vDSO reads is in [lo, hi]. */
	if (lo - d > VDSO_TOL_NS || d - hi > VDSO_TOL_NS)
		return VDSO_DRIFT;
	if (lo < VDSO_SLEEP_NS || hi - d > VDSO_TOL_NS || d - lo > VDSO_TOL_NS)
		return VDSO_UNCERTAIN;
	return VDSO_AGREES;
}

#endif
