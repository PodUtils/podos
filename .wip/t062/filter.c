/*
 * The seccomp filter of the stub in ptrace mode.
 *
 * In ptrace mode the kernel runs each guest system call through
 * PTRACE_SYSEMU: the host stops the call before seccomp runs, and the
 * call never runs on the host. So this filter sees only the system calls
 * of the stub code itself and a call that escapes PTRACE_SYSEMU (a defect
 * of the host kernel, or a legacy vsyscall that the host emulates).
 *
 * The guest pages and the stub pages are MAP_SHARED mappings of the
 * physical memory file. An escaped remap_file_pages(), mremap(), open()
 * of /proc/self/map_files, process_vm_writev() and so on would reach all
 * memory of the kernel. The filter permits only:
 *  - from the stub code page: recvmsg() on FD 0, close(), munmap() and
 *    mmap() below the stub with flags MAP_SHARED | MAP_FIXED only (the
 *    calls of run_batch());
 *  - from any address: kill(own PID, SIGSTOP) (the last call of
 *    real_init()), exit_group() (run_batch() on a receive error), and
 *    time(), gettimeofday() and getcpu() (they only read, and the host
 *    emulates them for a guest that calls the legacy vsyscall page).
 * Each other call kills the process. The kernel then sees a dead stub,
 * as for SIGKILL, and the guest process gets SIGSEGV.
 */
enum {
	PT_ARCH, PT_ARCH_OK, PT_ARCH_KILL,
	PT_NR, PT_EXIT_GROUP, PT_TIME, PT_GETTIMEOFDAY, PT_GETCPU, PT_KILL,
	PT_KILL_PID, PT_KILL_PID_OK, PT_KILL_SIG, PT_KILL_SIG_OK,
#if __BITS_PER_LONG > 32
	PT_IP_HI, PT_IP_HI_OK,
#endif
	PT_IP, PT_IP_PAGE, PT_IP_OK,
	PT_NR_STUB, PT_RECVMSG, PT_CLOSE, PT_MUNMAP, PT_MMAP,
	PT_FLAGS, PT_FLAGS_OK,
#if __BITS_PER_LONG > 32
	PT_FLAGS_HI, PT_FLAGS_HI_OK,
	PT_ADDR_HI, PT_ADDR_HI_ABOVE, PT_ADDR_HI_SAME,
#endif
	PT_ADDR, PT_ADDR_OK,
	PT_RECV_FD, PT_RECV_FD_OK,
	PT_DENY, PT_ALLOW, PT_LEN
};

/* The relative offset of a BPF jump from instruction FROM to TO */
#define PT_J(from, to) ((to) - (from) - 1)
#define PT_LD(off) BPF_STMT(BPF_LD | BPF_W | BPF_ABS, (off))
#define PT_ARG(n, hi) (offsetof(struct seccomp_data, args[n]) + 4 * (hi))
#define PT_JEQ(at, k, yes, no) \
	BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, (k), PT_J(at, yes), PT_J(at, no))

static __always_inline int ptrace_filter_install(unsigned long stub_start,
						 unsigned int pid)
{
	struct sock_filter filter[PT_LEN] = {
		[PT_ARCH] = PT_LD(offsetof(struct seccomp_data, arch)),
		[PT_ARCH_OK] = PT_JEQ(PT_ARCH_OK, UM_SECCOMP_ARCH_NATIVE,
				      PT_NR, PT_ARCH_KILL),
		[PT_ARCH_KILL] = BPF_STMT(BPF_RET | BPF_K,
					  SECCOMP_RET_KILL_PROCESS),

		[PT_NR] = PT_LD(offsetof(struct seccomp_data, nr)),
		[PT_EXIT_GROUP] = PT_JEQ(PT_EXIT_GROUP, __NR_exit_group,
					 PT_ALLOW, PT_TIME),
		[PT_TIME] = PT_JEQ(PT_TIME, __NR_time,
				   PT_ALLOW, PT_GETTIMEOFDAY),
		[PT_GETTIMEOFDAY] = PT_JEQ(PT_GETTIMEOFDAY, __NR_gettimeofday,
					   PT_ALLOW, PT_GETCPU),
		[PT_GETCPU] = PT_JEQ(PT_GETCPU, __NR_getcpu,
				     PT_ALLOW, PT_KILL),
		[PT_KILL] = PT_JEQ(PT_KILL, __NR_kill, PT_KILL_PID, PT_IP_FIRST),
		[PT_KILL_PID] = PT_LD(PT_ARG(0, 0)),
		[PT_KILL_PID_OK] = PT_JEQ(PT_KILL_PID_OK, pid,
					  PT_KILL_SIG, PT_DENY),
		[PT_KILL_SIG] = PT_LD(PT_ARG(1, 0)),
		[PT_KILL_SIG_OK] = PT_JEQ(PT_KILL_SIG_OK, SIGSTOP,
					  PT_ALLOW, PT_DENY),

		/* Each other call must come from the stub code page */
#if __BITS_PER_LONG > 32
		[PT_IP_HI] = PT_LD(offsetof(struct seccomp_data,
					    instruction_pointer) + 4),
		[PT_IP_HI_OK] = PT_JEQ(PT_IP_HI_OK, stub_start >> 32,
				       PT_IP, PT_DENY),
#endif
		[PT_IP] = PT_LD(offsetof(struct seccomp_data,
					 instruction_pointer)),
		[PT_IP_PAGE] = BPF_STMT(BPF_ALU | BPF_AND | BPF_K, 0xfffff000),
		[PT_IP_OK] = PT_JEQ(PT_IP_OK, stub_start & 0xfffff000,
				    PT_NR_STUB, PT_DENY),

		[PT_NR_STUB] = PT_LD(offsetof(struct seccomp_data, nr)),
		[PT_RECVMSG] = PT_JEQ(PT_RECVMSG, __NR_recvmsg,
				      PT_RECV_FD, PT_CLOSE),
		[PT_CLOSE] = PT_JEQ(PT_CLOSE, __NR_close, PT_ALLOW, PT_MUNMAP),
		[PT_MUNMAP] = PT_JEQ(PT_MUNMAP, __NR_munmap,
				     PT_ADDR_FIRST, PT_MMAP),
		[PT_MMAP] = PT_JEQ(PT_MMAP, STUB_MMAP_NR, PT_FLAGS, PT_DENY),

		/* mmap(): MAP_SHARED | MAP_FIXED only, no other flag */
		[PT_FLAGS] = PT_LD(PT_ARG(3, 0)),
		[PT_FLAGS_OK] = PT_JEQ(PT_FLAGS_OK, MAP_SHARED | MAP_FIXED,
				       PT_FLAGS_NEXT, PT_DENY),
#if __BITS_PER_LONG > 32
		[PT_FLAGS_HI] = PT_LD(PT_ARG(3, 1)),
		[PT_FLAGS_HI_OK] = PT_JEQ(PT_FLAGS_HI_OK, 0,
					  PT_ADDR_HI, PT_DENY),

		/* mmap() and munmap(): the address is below the stub */
		[PT_ADDR_HI] = PT_LD(PT_ARG(0, 1)),
		[PT_ADDR_HI_ABOVE] = BPF_JUMP(BPF_JMP | BPF_JGT | BPF_K,
					      stub_start >> 32,
					      PT_J(PT_ADDR_HI_ABOVE, PT_DENY),
					      0),
		[PT_ADDR_HI_SAME] = PT_JEQ(PT_ADDR_HI_SAME, stub_start >> 32,
					   PT_ADDR, PT_ALLOW),
#endif
		[PT_ADDR] = PT_LD(PT_ARG(0, 0)),
		[PT_ADDR_OK] = BPF_JUMP(BPF_JMP | BPF_JGE | BPF_K,
					(unsigned int)stub_start,
					PT_J(PT_ADDR_OK, PT_DENY),
					PT_J(PT_ADDR_OK, PT_ALLOW)),

		/* recvmsg(): FD 0, the socket to the kernel */
		[PT_RECV_FD] = PT_LD(PT_ARG(0, 0)),
		[PT_RECV_FD_OK] = PT_JEQ(PT_RECV_FD_OK, 0, PT_ALLOW, PT_DENY),

		[PT_DENY] = BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS),
		[PT_ALLOW] = BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
	};
	struct sock_fprog prog = {
		.len = PT_LEN,
		.filter = filter,
	};

	return stub_syscall3(__NR_seccomp, SECCOMP_SET_MODE_FILTER, 0,
			     (unsigned long)&prog);
}
