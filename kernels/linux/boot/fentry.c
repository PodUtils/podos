// SPDX-License-Identifier: 0BSD
// The check "fentry" (feat.c): a BPF program at the start and one at the end
// of a kernel function count its calls (T-192). bpftrace and the tools of BCC
// use such programs. They need BTF, the JIT and the function tracer: each
// function starts with a NOP, which the kernel turns into a call. A kernel
// without the tracer skips the check; builtin.list says which kernels have it.
#include <errno.h>
#include <fcntl.h>
#include <linux/bpf.h>
#include <linux/btf.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/syscall.h>
#include <unistd.h>
#include "kcheck.h"

// setuid() calls it from another source file, so the compiler cannot put its
// code into the caller.
#define TARGET "prepare_creds"
#define CALLS 3

// The id of the function name in the BTF of the kernel, or 0.
static unsigned int btf_func(const char *name)
{
	// The bytes after each type: the members, by kind.
	static const unsigned char each[32] = {
		[BTF_KIND_STRUCT] = 12, [BTF_KIND_UNION] = 12, [BTF_KIND_ENUM] = 8, [BTF_KIND_FUNC_PROTO] = 8,
		[BTF_KIND_DATASEC] = 12, [BTF_KIND_ENUM64] = 12,
	};
	static const unsigned char once[32] = {
		[BTF_KIND_INT] = 4, [BTF_KIND_ARRAY] = 12, [BTF_KIND_VAR] = 4, [BTF_KIND_DECL_TAG] = 4,
	};
	int fd = open("/sys/kernel/btf/vmlinux", O_RDONLY);
	unsigned int id = 0, n;
	size_t len = 0, max = 32 << 20;
	char *b = malloc(max), *p, *end, *str;
	struct btf_header *h = (void *)b;
	ssize_t r;

	while (fd >= 0 && b && len < max && (r = read(fd, b + len, max - len)) > 0)
		len += r;
	if (fd >= 0)
		close(fd);
	if (len < sizeof(*h) || h->magic != BTF_MAGIC) {
		free(b);
		return 0;
	}
	p = b + h->hdr_len + h->type_off;
	end = p + h->type_len;
	str = b + h->hdr_len + h->str_off;
	for (n = 1; p < end; n++) {
		struct btf_type *t = (void *)p;
		unsigned int kind = BTF_INFO_KIND(t->info);

		if (kind == BTF_KIND_FUNC && strcmp(str + t->name_off, name) == 0) {
			id = n;
			break;
		}
		p += sizeof(*t) + once[kind] + each[kind] * BTF_INFO_VLEN(t->info);
	}
	free(b);
	return id;
}

// Load a program of this kind and attach it: the descriptor of the link.
static int attach(int map, unsigned int id, int kind)
{
	struct bpf_insn prog[] = {
		{.code = BPF_ST | BPF_MEM | BPF_W, .dst_reg = BPF_REG_10, .off = -4, .imm = 0},
		{.code = BPF_ALU64 | BPF_MOV | BPF_X, .dst_reg = BPF_REG_2, .src_reg = BPF_REG_10},
		{.code = BPF_ALU64 | BPF_ADD | BPF_K, .dst_reg = BPF_REG_2, .imm = -4},
		{.code = BPF_LD | BPF_DW | BPF_IMM, .dst_reg = BPF_REG_1, .src_reg = BPF_PSEUDO_MAP_FD, .imm = map},
		{0},
		{.code = BPF_JMP | BPF_CALL, .imm = BPF_FUNC_map_lookup_elem},
		{.code = BPF_JMP | BPF_JEQ | BPF_K, .dst_reg = BPF_REG_0, .off = 2, .imm = 0},
		{.code = BPF_ALU64 | BPF_MOV | BPF_K, .dst_reg = BPF_REG_1, .imm = 1},
		{.code = BPF_STX | BPF_ATOMIC | BPF_DW, .dst_reg = BPF_REG_0, .src_reg = BPF_REG_1, .imm = BPF_ADD},
		{.code = BPF_ALU64 | BPF_MOV | BPF_K, .dst_reg = BPF_REG_0, .imm = 0},
		{.code = BPF_JMP | BPF_EXIT},
	};
	static char vlog[4096];
	union bpf_attr a;
	int fd, link;

	memset(&a, 0, sizeof(a));
	a.prog_type = BPF_PROG_TYPE_TRACING;
	a.expected_attach_type = kind;
	a.attach_btf_id = id;
	a.insns = (uintptr_t)prog;
	a.insn_cnt = sizeof(prog) / sizeof(prog[0]);
	a.license = (uintptr_t)"GPL";
	a.log_buf = (uintptr_t)vlog;
	a.log_size = sizeof(vlog);
	a.log_level = 1;
	fd = syscall(SYS_bpf, BPF_PROG_LOAD, &a, sizeof(a));
	if (fd < 0) {
		printf("podos-boot: fentry: load: %s: %s\n", strerror(errno), vlog);
		return -1;
	}
	memset(&a, 0, sizeof(a));
	a.raw_tracepoint.prog_fd = fd;
	link = syscall(SYS_bpf, BPF_RAW_TRACEPOINT_OPEN, &a, sizeof(a));
	if (link < 0)
		printf("podos-boot: fentry: attach: %s\n", strerror(errno));
	close(fd);
	return link;
}

int fentry_check(void)
{
	static const struct {
		int kind;
		const char *name;
	} k[] = {{BPF_TRACE_FENTRY, "fentry"}, {BPF_TRACE_FEXIT, "fexit"}};
	unsigned int id, zero = 0, i;
	union bpf_attr a;
	uint64_t n;
	int bad = 0, map, link, j;

	mount("tracefs", "/sys/kernel/tracing", "tracefs", 0, NULL);	// EBUSY when mounted
	if (access("/sys/kernel/tracing/available_filter_functions", F_OK) != 0) {
		printf("podos-boot: fentry: skip: no function tracer\n");
		return 0;
	}
	id = btf_func(TARGET);
	if (!id) {
		printf("podos-boot: fentry: no " TARGET " in the BTF\n");
		return 1;
	}
	for (i = 0; i < 2; i++) {
		memset(&a, 0, sizeof(a));
		a.map_type = BPF_MAP_TYPE_ARRAY;
		a.key_size = 4;
		a.value_size = 8;
		a.max_entries = 1;
		map = syscall(SYS_bpf, BPF_MAP_CREATE, &a, sizeof(a));
		link = map < 0 ? -1 : attach(map, id, k[i].kind);
		for (j = 0; j < CALLS; j++)
			syscall(SYS_setuid, 0);
		if (link >= 0)
			close(link);
		syscall(SYS_setuid, 0);	// no program is attached now: not counted
		n = 0;
		memset(&a, 0, sizeof(a));
		a.map_fd = map;
		a.key = (uintptr_t)&zero;
		a.value = (uintptr_t)&n;
		if (link < 0 || syscall(SYS_bpf, BPF_MAP_LOOKUP_ELEM, &a, sizeof(a)) != 0 || n != CALLS) {
			printf("podos-boot: fentry: %s counted %llu calls, not %d\n", k[i].name, (unsigned long long)n, CALLS);
			bad = 1;
		}
		close(map);
	}
	if (!bad)
		printf("podos-boot: fentry: a program at the start and one at the end of " TARGET " counted %d calls\n", CALLS);
	return bad;
}
