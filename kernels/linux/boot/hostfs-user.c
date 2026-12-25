// SPDX-License-Identifier: 0BSD
// The part of hostfs-init.c for a share with hostfs_owner=1000 (GitHub #75):
// uid 1000 creates, writes, changes, renames and removes files, and uid 1001 may
// not.
#define _GNU_SOURCE
#include <errno.h>
#include <stdio.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

extern int bad;
void ok(int good, const char *what);
int put(const char *path, const char *text);
int has(const char *path, const char *text);
void as_user(int uid, int mine);

// One user works on a share with hostfs_owner=1000. mine: it is that one.
void as_user(int uid, int mine)
{
	struct stat st;
	int p, n = 0;

	fflush(stdout);
	p = fork();
	if (p == 0) {
		bad = 0;
		if (setgid(uid) || setuid(uid))
			_exit(1);
		if (mine) {
			ok(!put("/a/mine", "first") && has("/a/mine", "first"), "uid 1000: create a file");
			ok(!put("/a/host-file", "changed") && has("/a/host-file", "changed"), "uid 1000: write to a file of the host");
			ok(!chmod("/a/mine", 0640) && !stat("/a/mine", &st) && (st.st_mode & 07777) == 0640 && st.st_uid == 1000,
			   "uid 1000: chmod");
			ok(!rename("/a/mine", "/a/mine2") && access("/a/mine", F_OK) && has("/a/mine2", "first"), "uid 1000: rename");
			ok(!mkdir("/a/dir", 0755) && !put("/a/dir/f", "f") && !unlink("/a/dir/f") && !rmdir("/a/dir"),
			   "uid 1000: a directory");
			ok(!unlink("/a/mine2") && access("/a/mine2", F_OK), "uid 1000: unlink");
			ok(!put("/a/left", "guest") && !chmod("/a/left", 0600), "uid 1000: a file for the host");
		} else {
			ok(put("/a/other", "x") && errno == EACCES, "uid 1001: create a file");
			ok(put("/a/host-file", "x") && errno == EACCES, "uid 1001: write to a file of uid 1000");
			ok(!has("/a/left", "guest") && errno == EACCES, "uid 1001: read a file with mode 0600");
			ok(chmod("/a/host-file", 0666) && errno == EPERM, "uid 1001: chmod");
			ok(rename("/a/host-file", "/a/x") && errno == EACCES && unlink("/a/host-file") && errno == EACCES,
			   "uid 1001: rename and unlink");
		}
		fflush(stdout);
		_exit(bad);
	}
	ok(p > 0 && waitpid(p, &n, 0) == p && n == 0, mine ? "the work of uid 1000" : "uid 1001 is kept out");
}
