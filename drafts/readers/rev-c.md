=== rev-guard ===
HOLD

## BLOCKERS

1. **An interrupted `um_held_mark()` can still cost an idle writer its process. Shown by the code.** A writer marked at 16 MiB fills its pipes to 80 MiB while the host has room. The next walk times out inside that writer. `um_held_mark()` retains the old 16 MiB entry, and `um_mark_kernel()` sets `at = now`. At the next shortage, `um_held_pick()` finds the old entry before checking `um_held_reached`. Its apparent 64 MiB growth can qualify it for termination. Give the boundary check precedence over the saved entry:

   ```c
   if (task_pid_nr(t) > um_held_reached && t->start_time <= um_held_when)
           pages = 0;
   else if (i < um_nr_held_marks)
           pages -= min(pages, um_held_marks[i].pages);
   ```

2. **`um_exact_part()` can publish an old answer as current. Shown by the code.** After a complete look, forked workers can shrink below 16 MiB. The next large pass returns at `!n` before clearing `um_share_look`. `um_family_pick()` can still select those workers using their former shares. The `busy` return also bypasses invalidation. Move the existing `if (large)` block that clears `um_share_look` and advances `um_share_looks` above `if (!n)`.

3. **The host recheck can authorize a kill using the previous reading. Shown by the code.** In `um_end_for_host()`, the host can regain its reserve during the retry. If the subsequent `um_host_look()` times out, it sets `um_host_late` and can reuse the previous low reading. Also, the retry can itself break off. Immediately after the final `um_host_look()`, add:

   ```c
   if (um_host_late || um_exact_broken)
           return;
   ```

4. **Reading `/proc/inproc_memory` now holds a guest spinlock across host `fstat`. Lock scope shown by the code, stall duration host-dependent.** `um_state_line()` calls `um_guest_used()` → `um_held()` while locked. A delayed reader can make the guard spin while publishing a victim or formatting its own status. Replace the function-scope guard with the following and pass `name` to `scnprintf()`:

   ```c
   char name[sizeof(um_last_ended)];

   spin_lock(&um_last_lock);
   strscpy(name, um_last_ended);
   spin_unlock(&um_last_lock);
   ```

## LATER

`um_note_ended()` also reads `t->comm` before acquiring `um_last_lock`. A rename concurrent with victim reporting could therefore publish a mixed source name despite the protected destination. **To be checked** against this tree’s rename implementation. For writers serialized by `task_lock(t)`, surround the existing `snprintf()` with `task_lock(t);` and `task_unlock(t);`.

The file-count cadence and family check on the crowd path match the patch text. Build and runtime behavior remain unverified.

=== rev-move ===
HOLD

## BLOCKERS

**0158 — `um_move_run()` can reject a move that previously preserved every byte. Shown by the code.** A private VMA can contain a guest-owned page after direct I/O. If the host refuses to move that page’s cached mapping, `mincore()` reports it mapped and the new code returns a short count. Previously, `move_page_tables()` could move the authoritative guest PTE and complete the syscall. The new path returns `ENOMEM` and can even kill the process if moving an earlier private page back fails.

The smallest change for this regression is to pass `a->vma->vm_mm` into `um_move_run()` as `struct mm_struct *mm` and replace its final refusal test with:

```c
if (ret != (long)(to + done)) {
	unsigned long addr = from + done;

	if (um_next_guest_page(mm, addr, addr + PAGE_SIZE) != addr &&
	    um_host_mapped(addr))
		break;
}
```

**0158 — `um_unmap_moved()` ignores a refusal on the rollback path. Likely data corruption.** Unmapping a guest page from the middle of a host mapping can require a split and fail with `ENOMEM`. Its alias then survives at the destination. After `um_move_fn()` releases `sync_tlb_lock`, reclaim can invalidate the old PTE and free the page. `um_vma_move_back()` can carry that stale alias back to the original address. A sibling thread can access the mapping directly. The safer repair covering both findings is to move only the private runs between entries visited by `um_each_guest_page()`, in both directions. This also covers entries awaiting a TLB flush. The refusal-test change alone does not repair the alias.

## LATER

**0157 — the ten-claim reproducer is fixed, but releasing claims can leave excess processes. Shown by the code.** Both admission checks now discount promises. If slow execs subsequently fail or take matching kept processes, `um_hp_promised()` only decrements the count. Excess clean processes can occupy host PID slots until another exec consumes them. Under `um_list_lock`, after `um_promises--`, detach one clean entry when `um_nr_clean - um_promises > UM_CLEAN_MAX`, decrement both pool counters and send it `UM_GO_EMPTY` after unlocking. In `um_hp_recycle()`, before the reusable check, add `if (empty && hp->clean) goto end;` so that entry actually exits.

**0158 edge paths.** Private zero-length duplication is rejected before the move. Growth maps the tail only on success. `DONTUNMAP` failure selects the new VMA for cleanup. `FIXED` already removes the destination first. On 6.17+, `remap_move()` rejects a leading source hole before destination unmap, so retrying an already moved prefix does not itself erase it. Earlier successful guest VMAs can remain moved under the existing multi-VMA semantics. Build status and timing remain unverified.

=== rev-smp ===
HOLD

## BLOCKERS

- **0178, `do_syscall_stub()` — shown by the code.** A ptrace FD send failure skips `PTRACE_CONT`, but `gone` records `-ESRCH` for a stub that can still be alive. `syscall_stub_flush()` clears that error after returning it once. The seccomp failure path explicitly kills the stub. Give ptrace the same guarantee. Inside `if (send_stub_fds(mm_idp))`, insert `os_sigkill(pid);` before `err = -ESRCH;`.
- **0178, `get_stub_fd()` — shown by the code.** When a full batch fails, this function immediately writes the next FD into slot zero and sets `syscall_fd_num = 1`. `syscall_stub_alloc()` then discards the corresponding operation. The resulting count describes a nonexistent operation. Replace the standalone `do_syscall_stub(mm_idp);` in `get_stub_fd()` with `if (do_syscall_stub(mm_idp)) return 0;`. The negative batch length already makes the allocator discard the operation.

## LATER

- **0176 — shown by the code.** `read_limits()` skips the loop on refusal, caps a positive byte count at the mask size, and selects one CPU for an empty result.
- **0177 — shown by the code.** With three available processes, normal `auto` startup reaps the probe children, retries with three, and skips `init_seccomp()`. `uml_seccomp_config()` remembers `on` or `auto` across `off` in either order with `never`. Separately, `--check-host` still runs `need_tasks()` once before mode selection and can report seccomp usable with only three slots.
- **0178 receive — shown by the code.** `run_batch()` requires one byte, neither truncation flag, and an exact `SCM_RIGHTS` payload. Its outer length check accepts gVisor’s unpadded length.
- **0179 — shown by the code.** Architecture, syscall exceptions, stub instruction page, receive FD and mmap flags lead to the intended targets. Munmap jumps directly to the range check. On 64-bit, load address-high, reject excess, negate, add stub-high, save in X. Load address-low. A borrow restores X, rejects zero, decrements and saves X again. Load length-high. Greater denies, smaller allows, equality compares length-low against the low-word difference. On 32-bit the address bound precedes subtraction. All comparison exits reach the intended verdict.
- **0188 — shown by the code.** Both handoffs exclude local interrupts and preemption. The blocking futex wait follows IRQ restoration. A completed driver `EINTR` reaches the guest. `SA_RESTART` covers every installed handler, including cloned slots, but kicks are masked during handler futex waits, FD receipt and batch calls. **To be checked:** gVisor’s saved RCX on a rewound ioctl. A missing return address would select `-ERESTARTNOINTR` for a pending guest signal. Disabling syscall rewriting does not establish that register value. No build, timing measurement or ordinary-use regression was verified.

=== rev-hostfs ===
HOLD

**BLOCKERS**

- **0184, `hostfs_first_fd` — shown by the code.** Lookup finds A, open obtains B, then the name disappears or denotes C. `hostfs_named()` returns false, so hostfs installs B’s descriptor and metadata on A’s inode. A subsequent `O_TRUNC` can truncate B. Failed `stat_fd()` also reaches descriptor installation. For named opens, propagate the stat error and require `if (!hostfs_inode_test(inode, &st)) return -ESTALE;`. Preserve the single-file mount exception.
- **That check needs a copy-up exception — shown by the code.** An ordinary first writable open can itself change the host overlay inode number or birth time. `hostfs_first_fd()` sees the changed identity at both the descriptor and the name and returns `ESTALE`. A guest overlay using `dentry_open()` receives the error directly. In `open_file_or_dir()`, capture `err = stat_fd(seen, &before);` before opening the pinned `seen` through proc. Propagate errors. On that pinned path accept `hostfs_inode_test(inode, &before) || hostfs_inode_test(inode, &st)`. Use only the post-open test on the pathname fallback.
- **`hostfs_create` / `hostfs_open` — shown by the code.** Creation now selects the inode by descriptor, but the ensuing open checks the name again. A host rename after successful exclusive creation can turn success into `ESTALE`, followed by `EEXIST` on retry. For a descriptor installed by this creation, skip the cached-mode name check with `if (file->f_mode & FMODE_CREATED) return 0;`. Separately, `file_create()` already swallows host `EEXIST`. Preserve it for exclusive creates by passing exclusivity from `.atomic_open` and conditioning the fallback on `fd == -EEXIST && !excl`.
- **`reopen_file` — shown by the code.** Two pathname snapshots cannot authorize the subsequent proc open across a host rename. Zero link count skips the check altogether. For linked files, derive a relative candidate and use `new = open_file_or_dir(root, rel, flags, special);`, then verify the returned descriptor’s device and inode against the held descriptor before publishing it. Return `-ESTALE` if membership cannot be established.
- **`hostfs_open` — shown by the code.** Cached `stat_fd()` failure grants success, as do pathname allocation failure and most `stat_file()` errors. Return those errors explicitly. Make `hostfs_named()` return an integer status, with `0` for a match and `-ESTALE` for a confirmed mismatch.

**LATER**

The positive-byte write guard and successful-truncate sequence increment implement their stated length fixes. `hostfs_refresh()` still invalidates pages before rejecting an obsolete answer. Ordinary-open latency on NFS/FUSE remains unmeasured.

**0016:** `tcp_ooo_add()` checks both ring copies before publishing a range and clears all ranges on a short copy. No ordinary-path regression is evident there. `tcp_keep_from_tap()` skips malformed entries and continues. Helper declaration order, length validation and compilation remain to be checked against the missing `tcp.c`.