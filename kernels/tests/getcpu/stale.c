// SPDX-License-Identifier: 0BSD
// Link this negative control with --wrap=sched_getcpu.
int __real_sched_getcpu(void);
int __wrap_sched_getcpu(void)
{
	static int initial = -1;
	if (initial == -1)
		initial = __real_sched_getcpu();
	return initial;
}
