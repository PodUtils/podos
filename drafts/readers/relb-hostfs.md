HOLD

**1. RELEASE BLOCKERS**

- **0182, `hostfs_open` — shown by the code.** A guest writer opens a log with `O_WRONLY`. The host rotates it and puts a new log at the same name. A guest reader opening that name through the still-live dentry now passes the early `hi->mode` check because 0182 also recorded `FMODE_READ`. It reads the old log. Previously this particular reader reopened the pathname. Verify the identity of ordinary named opens before returning from the mode fast path. On mismatch, drop the dentry and return `ESTALE`.

- **0182, `hostfs_first_fd` — shown by the code.** A guest `O_PATH` handle pins inode A without installing a host FD. The host replaces the name with B. The first ordinary open now copies B’s owner, group, link count and length into A while retaining A’s inode number and permission bits. `fstat` on the retained handle reports attributes from two files. Binding the wrong first FD was already possible. Publishing B’s attributes on A is new. Require a successful `stat_fd` and `hostfs_inode_test` before installation, and retry a mismatched pathname. In `hostfs_create`, obtain the inode from the created FD’s stat.

- **0182, `hostfs_first_fd` and `hostfs_refresh` — shown by the code.** The first opener samples length 100. The host appends 100 bytes. A guest lookup through another hard link publishes length 200. The first opener then publishes 100 because neither observation increments `seq`. On an ordinary share, the next guest append can overwrite the host’s last 100 bytes. Previously the first opener made no such size assignment. Hold the same per-inode mutex across both stat-and-update paths. `hostfs_first_fd` already runs under `open_mutex`.

- **0182, `hostfs_open` and `reopen_file` — shown by the code.** A guest bind-mounts a shared file and opens it for reading. The host moves it outside the share and puts a writable replacement at the original name. A write open through the bind mount can pass the pathname permission check, then acquire `O_RDWR` on the moved file through the host’s `/proc/self/fd`, provided the UML host account can write it. This grants new write access outside the configured share. For access upgrades, open beneath the share and compare with the pinned FD. Refuse the upgrade if identity cannot be established.

**2. Smaller or pre-existing issues**

- **`hostfs_setattr` — shown by the code.** If the host grew the file, truncating it to the guest’s cached size can succeed without advancing `seq`. A pending refresh can restore the pre-truncate length. Advance `seq` and publish the requested size together under `i_lock` after every successful size operation.
- **`hostfs_perform_write` — shown by the code, pre-existing.** A refused write beyond EOF can extend guest `i_size` to the attempted offset even when the host accepted zero bytes. Update the extent only after positive progress.

**What is right.** 0180 rejects a hard-link lookup’s stale size sample when a guest write completes between sampling and publication. 0181’s `SIGXFSZ` disposition lets UML receive `EFBIG` and keep running. For a named mode upgrade with an existing FD, 0182 compares both live descriptors before `dup3`, protecting the original writer during rotation.