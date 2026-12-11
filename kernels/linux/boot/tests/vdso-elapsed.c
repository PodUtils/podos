// SPDX-License-Identifier: 0BSD
/* cc -std=c11 -Wall -Wextra -Werror vdso-elapsed.c && ./a.out */
#include <stdio.h>

#include "../vdso-elapsed.h"

int main(void)
{
	struct test {
		const char *name;
		struct vdso_window start, end;
		enum vdso_elapsed expected;
	};
	static const struct test cases[] = {
		{"equal", {0,0,0}, {500000000,500000000,500000000}, VDSO_AGREES},
		{"narrow endpoint windows", {0,250,500}, {500100500,500100750,500101000}, VDSO_AGREES},
		{"wide end, release delta ambiguous", {0,0,0}, {500296960,500296960,502279936}, VDSO_UNCERTAIN},
		{"same clocks, narrow sample after gap", {0,0,0}, {502279936,502279936,502280192}, VDSO_AGREES},
		{"same totals, narrow windows prove drift", {0,0,0}, {502279680,500296960,502279936}, VDSO_DRIFT},
		{"one ms behind", {0,0,0}, {501000000,500000000,501000000}, VDSO_AGREES},
		{"one ms ahead", {0,0,0}, {500000000,501000000,500000000}, VDSO_AGREES},
		{"over tolerance behind", {0,0,0}, {501000001,500000000,501000001}, VDSO_DRIFT},
		{"over tolerance ahead", {0,0,0}, {500000000,501000001,500000000}, VDSO_DRIFT},
		{"uncertain at boundary", {0,0,0}, {501000000,500000000,501000001}, VDSO_UNCERTAIN},
		{"vDSO short", {0,0,0}, {500000000,499999999,500000000}, VDSO_SHORT},
		{"system call short", {0,0,0}, {499999998,500000000,499999999}, VDSO_SHORT},
		{"system call floor uncertain", {0,0,1}, {500000000,500000000,500000001}, VDSO_UNCERTAIN},
		{"start read error", {-1,0,0}, {500000000,500000000,500000000}, VDSO_INVALID},
		{"end read error", {0,0,0}, {500000000,-1,500000000}, VDSO_INVALID},
		{"vDSO rollback", {2,2,2}, {500000002,1,500000002}, VDSO_INVALID},
		{"system call rollback", {0,0,2}, {1,500000000,500000000}, VDSO_INVALID},
		{"end window inverted", {0,0,0}, {500000001,500000001,500000000}, VDSO_INVALID},
	};
	for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
		const struct test *t = &cases[i];
		if (vdso_elapsed_check(t->start, t->end) != t->expected) {
			fprintf(stderr, "FAIL: %s\n", t->name);
			return 1;
		}
	}
	printf("PASS: %zu vDSO elapsed-time cases\n", sizeof(cases) / sizeof(cases[0]));
	return 0;
}
