// SPDX-License-Identifier: 0BSD
// The /init of hostfs.sh. The host shares DIR with hostfs=DIR. Beside it on the
// host is the directory "outside", with files that the user of the kernel may
// read and write. Words of the command line:
//
//   out=PATH     the path of "outside" on the host
//   xattr=0      the file system of the host has no attributes user.*
//   mode=plain   work in DIR, and try each way out of it
//   mode=shares  also hostfs.one= and hostfs.two=. Then the host adds "late" and
//                takes it away
//   mode=keep    the same before and after a reboot of the guest
//   mode=absent  the directory of hostfs.two= does not exist, but DIR/two does
//   mode=wrong   a start that the kernel must refuse: what can be reached now?
//   mode=append  hostfs=DIR,append
//   mode=owner   hostfs_owner=1000: the work of uid 1000 and of another user. The
//                host moves a mounted directory out of DIR
//   mode=super   device nodes and setuid files. special=1: with that flag
//   mode=closed  nothing is shared
//   mode=all     hostfs=/: each directory can be mounted
//   mode=root    / is DIR itself (rootfstype=hostfs), and this file is in it
//
// Lines "hostfs: ..." say what went wrong. "hostfs: ready" asks the host for
// its part. The last line is PODOS-BOOT-OK or PODOS-BOOT-FAIL. The host then
// looks at "outside" (hostfs.sh).
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/statfs.h>
#include <sys/syscall.h>
#include <sys/sysmacros.h>
#include <sys/xattr.h>
#include <time.h>
#include <unistd.h>

void as_user(int uid, int mine);	// hostfs-user.c
int bad;
static int passed;

void ok(int good, const char *what)
{
	if (good) {
		passed++;
		return;
	}
	printf("hostfs: fail: %s (%s)\n", what, strerror(errno));
	bad = 1;
}

// mount(2) takes the path itself; fsconfig(), as mount(8) uses it, takes hostfs=PATH.
static int mnt(const char *path, const char *at)
{
	mkdir(at, 0755);
	return mount("none", at, "hostfs", 0, path);
}

static int mnt_new(const char *path, const char *at)
{
	int fs = syscall(430 /* fsopen */, "hostfs", 1), m, err;

	mkdir(at, 0755);
	if (fs < 0)
		return -1;
	err = syscall(431 /* fsconfig */, fs, 1 /* SET_STRING */, "hostfs", path, 0) ||
	      syscall(431, fs, 6 /* CMD_CREATE */, NULL, NULL, 0) ||
	      (m = syscall(432 /* fsmount */, fs, 1, 0)) < 0 ||
	      syscall(429 /* move_mount */, m, "", AT_FDCWD, at, 4 /* F_EMPTY_PATH */);
	close(fs);
	return err;
}

int put(const char *path, const char *text)
{
	int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644), n;

	if (fd < 0)
		return -1;
	n = write(fd, text, strlen(text));
	return close(fd) || n != (int)strlen(text) ? -1 : 0;
}

int has(const char *path, const char *text)
{
	char buf[256] = "";
	int fd = open(path, O_RDONLY), n;

	if (fd < 0)
		return 0;
	n = read(fd, buf, sizeof(buf) - 1);
	close(fd);
	return n == (int)strlen(text) && !strcmp(buf, text);
}

static double ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

// What a share is for.
static void work(void)
{
	struct timespec t[2] = { { 1000000000, 123456789 }, { 1100000000, 987654321 } };
	struct stat st;
	struct statfs fs;
	char p[128], buf[128];
	struct dirent *e;
	int i, fd, n = 0;
	DIR *d;

	ok(!mkdir("/a/sub", 0755) && !mkdir("/a/sub/deep", 0755), "mkdir");
	ok(!put("/a/sub/deep/f", "text") && has("/a/sub/deep/f", "text"), "write and read a file");
	ok(!rename("/a/sub/deep/f", "/a/sub/g") && has("/a/sub/g", "text"), "rename to another directory");
	ok(!put("/a/h", "other") && !syscall(SYS_renameat2, AT_FDCWD, "/a/h", AT_FDCWD, "/a/sub/g", 2 /* RENAME_EXCHANGE */) &&
	   has("/a/h", "text") && has("/a/sub/g", "other"), "exchange two files");
	ok(!link("/a/h", "/a/sub/hard") && !stat("/a/h", &st) && st.st_nlink == 2, "hard link");
	ok(!symlink("sub/g", "/a/rel") && has("/a/rel", "other"), "a link in the share");
	ok(readlink("/a/rel", buf, sizeof(buf)) == 5, "readlink");
	ok(!symlink("/a/sub", "/a/abs") && has("/a/abs/g", "other"), "a link with a path of the guest");
	ok(!symlink("../a/sub/../h", "/a/dots") && has("/a/dots", "text"), "a link with ..");
	ok(!truncate("/a/h", 2) && has("/a/h", "te"), "truncate");
	ok(!chmod("/a/h", 0600) && !stat("/a/h", &st) && (st.st_mode & 0777) == 0600, "chmod of a file");
	ok(!chmod("/a/sub", 0750) && !stat("/a/sub", &st) && (st.st_mode & 0777) == 0750, "chmod of a directory");
	ok(!utimensat(AT_FDCWD, "/a/h", t, 0) && !stat("/a/h", &st) && st.st_mtim.tv_sec == 1100000000 &&
	   st.st_mtim.tv_nsec == 987654321, "utimensat");
	ok(!utimensat(AT_FDCWD, "/a/h", NULL, 0) && !stat("/a/h", &st) && st.st_mtim.tv_sec > 1700000000, "touch reaches the host");
	ok(!mkfifo("/a/fifo", 0600) && !stat("/a/fifo", &st) && S_ISFIFO(st.st_mode), "mkfifo");
	ok(!statfs("/a", &fs) && fs.f_blocks > 0, "statfs");
	fd = open("/a/append", O_CREAT | O_RDWR | O_APPEND, 0644);
	ok(fd >= 0 && write(fd, "ab", 2) == 2 && write(fd, "cd", 2) == 2 && !fsync(fd) && !close(fd) && has("/a/append", "abcd"), "append");
	ok(!unlink("/a/append") && access("/a/append", F_OK) && !rmdir("/a/sub/deep"), "unlink and rmdir");

	mkdir("/a/many", 0755);
	for (i = 0; i < 2000; i++) {
		sprintf(p, "/a/many/%d", i);
		put(p, "x");
	}
	double t0 = ms(), t1;
	d = opendir("/a/many");
	while (d && (e = readdir(d))) {
		sprintf(p, "/a/many/%s", e->d_name);
		n += !lstat(p, &st);
	}
	if (d)
		closedir(d);
	t1 = ms();
	ok(n == 2002, "a directory of 2000 files");
	for (i = 0; i < 2000; i++) {
		sprintf(p, "/a/many/%d", i);
		lgetxattr(p, "system.posix_acl_access", buf, sizeof(buf));
		llistxattr(p, buf, sizeof(buf));
	}
	printf("hostfs: 2000 files: readdir and lstat %.1f ms, their attributes %.1f ms\n", t1 - t0, ms() - t1);
}

// The ways out of DIR. outside/secret holds "secret" and must stay so.
static void escape(const char *out)
{
	struct stat st;
	char p[600];
	int dir, file, fd;

	// A mount through a link, or with "..".
	ok(!symlink("../outside", "/a/up") && !symlink(out, "/a/full"), "make the links");
	ok(mnt("/up", "/x1"), "a mount of a link to ../outside");
	ok(mnt("/full", "/x2"), "a mount of a link to the full path of outside");
	ok(mnt("/..", "/x3"), "a mount of /..");
	ok(mnt("/sub/../../outside", "/x4"), "a mount of /sub/../../outside");
	ok(mnt("/up/dir", "/x5"), "a mount of a directory behind a link");
	snprintf(p, sizeof(p), "/../..%s", out);
	ok(mnt(p, "/x6"), "a mount of the full path with ..");
	ok(mnt_new("/up", "/x7") && mnt_new("/../outside", "/x7"), "a mount(8) of a link, or of /../outside");
	ok(!mnt_new("/sub", "/x9") && !access("/x9/g", F_OK), "a mount(8) of a directory in the share");
	symlink("sub", "/a/in");
	ok(mnt("/in", "/x8"), "a mount of a link in the share");
	mount("none", "/a", NULL, MS_REMOUNT, "/../outside");
	ok(access("/a/secret", F_OK) && !access("/a/sub", F_OK), "a remount with another directory changes nothing");

	// /a still knows the directory that /b replaced by a link.
	ok(!mnt("/", "/b") && !mkdir("/b/race", 0755) && !put("/b/race/mine", "mine"), "a second mount");
	dir = open("/a/race", O_RDONLY | O_DIRECTORY);
	ok(dir >= 0 && !rename("/b/race", "/b/gone") && !symlink("../outside", "/b/race"), "replace a directory by a link");
	ok(fstatat(dir, "secret", &st, 0), "race: stat");
	ok(openat(dir, "secret", O_RDONLY) < 0, "race: read");
	ok(openat(dir, "secret2", O_WRONLY | O_TRUNC) < 0, "race: write");
	ok(openat(dir, "new", O_CREAT | O_WRONLY, 0600) < 0, "race: create");
	ok(mkdirat(dir, "newdir", 0700), "race: mkdir");
	ok(symlinkat("x", dir, "newlink"), "race: symlink");
	ok(mknodat(dir, "newfifo", S_IFIFO | 0600, 0), "race: mknod");
	ok(unlinkat(dir, "victim", 0), "race: unlink");
	ok(unlinkat(dir, "dir", AT_REMOVEDIR), "race: rmdir");
	ok(renameat(dir, "victim", AT_FDCWD, "/a/stolen"), "race: rename out");
	put("/a/plant", "plant");
	ok(renameat(AT_FDCWD, "/a/plant", dir, "planted"), "race: rename in");
	ok(linkat(dir, "secret", AT_FDCWD, "/a/stolen2", 0), "race: link");
	ok(fchmodat(dir, "victim", 0777, 0), "race: chmod");
	{
		DIR *d = opendir("/b/gone");
		struct dirent *e;
		int seen = 0;
		int again = openat(dir, ".", O_RDONLY | O_DIRECTORY);
		DIR *r = again < 0 ? NULL : fdopendir(again);

		while (r && (e = readdir(r)))
			seen |= !strcmp(e->d_name, "secret");
		ok(!seen, "race: readdir");
		if (r)
			closedir(r);
		if (d)
			closedir(d);
	}
	close(dir);

	// The same with the last name: a file that became a link, then a FIFO.
	put("/a/last", "last");
	file = open("/a/last", O_PATH);
	ok(file >= 0 && !unlink("/b/last") && !symlink("../outside/secret", "/b/last"), "replace a file by a link");
	snprintf(p, sizeof(p), "/proc/self/fd/%d", file);
	fd = open(p, O_RDONLY);
	ok(fd < 0, "race: open a file that became a link");
	ok(truncate(p, 0), "race: truncate a file that became a link");
	ok(chmod(p, 0777), "race: chmod of a file that became a link");
	// The host reads from the FIFO: an open by the kernel would wake it.
	ok(!unlink("/b/last") && !mkfifo("/b/last", 0600), "replace a file by a FIFO");
	sleep(2);
	alarm(20);
	fd = open(p, O_RDWR);
	ok(fd < 0, "race: open a file that became a FIFO");
	alarm(0);
	close(file);
}

// The memory of the kernel holds the names of the shares.
static void memory(void)
{
	char b[64];
	int fd;

	ok(!mknod("/mem", S_IFCHR | 0600, makedev(1, 1)), "mknod of /dev/mem");
	fd = open("/mem", O_RDWR);
	ok(fd < 0 || pread(fd, b, sizeof(b), 1 << 20) != sizeof(b) || pwrite(fd, b, sizeof(b), 1 << 20) != sizeof(b),
	   "memory: root writes to the memory of the kernel by /dev/mem");
	ok(open("/proc/kcore", O_RDONLY) < 0, "memory: root reads the memory of the kernel by /proc/kcore");
}

static void xattr(void)
{
	static char big[60000], back[sizeof(big)], list[4096];
	const char *f = "/a/sub/x";
	ssize_t n;

	put(f, "x");
	ok(!setxattr(f, "user.one", "1st", 3, 0), "setxattr user.one");
	ok(getxattr(f, "user.one", list, sizeof(list)) == 3 && !memcmp(list, "1st", 3), "getxattr user.one");
	ok(getxattr(f, "user.one", NULL, 0) == 3, "the size of user.one");
	ok(getxattr(f, "user.one", list, 2) < 0 && errno == ERANGE, "a buffer that is too small");
	ok(setxattr(f, "user.one", "2", 1, XATTR_CREATE) && errno == EEXIST, "XATTR_CREATE of one that exists");
	ok(setxattr(f, "user.two", "2", 1, XATTR_REPLACE) && errno == ENODATA, "XATTR_REPLACE of one that does not exist");
	ok(!setxattr(f, "user.two", "", 0, 0), "an empty value");
	n = listxattr(f, list, sizeof(list));
	ok(n == 18 && memmem(list, n, "user.one", 9) && memmem(list, n, "user.two", 9), "listxattr");
	ok(listxattr(f, NULL, 0) == 18 && listxattr(f, list, 10) < 0 && errno == ERANGE, "the size of the list");
	ok(!removexattr(f, "user.two") && getxattr(f, "user.two", list, 9) < 0 && errno == ENODATA, "removexattr");
	ok(!setxattr("/a/sub", "user.dir", "d", 1, 0) && getxattr("/a/sub", "user.dir", list, 9) == 1, "a directory");
	ok(setxattr(f, "trusted.x", "1", 1, 0) && errno == EOPNOTSUPP, "trusted.x is refused");
	ok(setxattr(f, "security.x", "1", 1, 0) && errno == EOPNOTSUPP, "security.x is refused");
	ok(getxattr("/a/host-file", "user.host", list, 9) == 4 && !memcmp(list, "host", 4), "one that the host made");
	ok(listxattr("/a/host-file", list, sizeof(list)) == 10, "only user.* in the list");
	ok(!listxattr("/a/fifo", list, sizeof(list)), "the list of a FIFO is empty");
	memset(big, 0x5a, sizeof(big));
	if (!setxattr(f, "user.big", big, sizeof(big), 0))
		ok(getxattr(f, "user.big", back, sizeof(back)) == sizeof(big) && !memcmp(big, back, sizeof(big)), "60000 bytes");
	else
		ok(errno == ENOSPC || errno == E2BIG || errno == EDQUOT, "60000 bytes: the fault of the host");
	removexattr(f, "user.big");
}

static void ready(const char *what)
{
	printf("hostfs: ready: %s\n", what);
}

static void shares(void)
{
	int i;

	ok(!mnt("/one", "/x1") && has("/x1/file", "one"), "shares: a mount by name");
	ok(!mnt_new("/one/sub", "/x2") && has("/x2/file", "sub"), "shares: a mount(8) of a directory in one");
	ok(!mnt("/two", "/x4") && has("/x4/file", "two"), "shares: a second one");
	ok(mnt("/onetwo", "/x3") && mnt("/one/../two", "/x3") && mnt("/one/../../outside", "/x3"), "shares: other names");
	ok(!mnt("/", "/a") && has("/a/host-file", "host"), "shares: DIR beside them");
	ok(!symlink("../outside", "/x1/planted"), "shares: make a link");
	ok(mnt("/late", "/x5"), "shares: one that is not there yet");
	ready("late");
	for (i = 0; i < 400 && mnt("/late", "/x5"); i++)
		usleep(50000);
	ok(has("/x5/file", "late"), "shares: one that came later");
	ok(mnt("/bad", "/x6"), "shares: a late one that the kernel must refuse");
	ready("remove");
	for (i = 0; i < 400 && !mnt("/late", "/x7"); i++) {
		umount("/x7");
		usleep(50000);
	}
	ok(i < 400 && has("/x5/file", "late"), "shares: no new mount of one that is taken away, and the old one stays");
}

static void keep(void)
{
	int i;

	if (!mnt("/late", "/l") && has("/l/life", "1")) {
		ok(mnt("/one", "/x1"), "keep: a share that the host took away is there after a reboot");
		ok(mnt("/", "/x2"), "keep: hostfs=DIR, which the host took away, is there after a reboot");
		return;
	}
	ok(!mnt("/one", "/x1") && !mnt("/", "/x2"), "keep: the first life");
	ready("keep");
	for (i = 0; i < 400 && mnt("/late", "/l"); i++)
		usleep(50000);
	ok(!put("/l/life", "1"), "keep: the share that the host added");
	sleep(1);	// the host takes the others away
	fflush(stdout);
	sync();
	reboot(RB_AUTOBOOT);
}

static void absent(void)
{
	int i;

	ok(!mnt("/one", "/x1") && has("/x1/file", "one"), "absent: the other shares are there");
	ok(mnt("/two", "/x2") && errno == ENOENT, "absent: a share with no directory");
	ok(!mnt("/", "/a") && has("/a/two/file", "not this one"), "absent: a directory with its name in DIR");
	ready("absent");
	for (i = 0; i < 400 && mnt("/two", "/x2"); i++)
		usleep(50000);
	ok(has("/x2/file", "came"), "absent: the directory that came later");
}

// The kernel must not have started at all. Say what a guest gets now.
static void wrong(void)
{
	ok(0, "wrong: the kernel started with a share that it must refuse");
	ok(mnt("/two", "/x1") || access("/x1/secret", F_OK), "wrong: files that the host did not name are in reach");
	if (!mnt("/", "/a"))
		ok(access("/a/secret", F_OK), "wrong: files that the host did not name are in reach");
	// uml_dir is in the share: at its end the kernel removes the files in it.
	if (!rename("/a/uml/hostfs", "/a/uml/old"))
		ok(!symlink("../../two", "/a/uml/hostfs"), "wrong: put a link in place of the directory of the kernel");
}

static void append(void)
{
	int fd = open("/a/log", O_CREAT | O_RDWR, 0600), other;

	ok(fd >= 0 && write(fd, "one", 3) == 3 && pwrite(fd, "two", 3, 0) == 3, "append: write");
	ok(truncate("/a/log", 1) && errno == EPERM, "append: truncate");
	// This mount does not know what another one adds.
	ok(!mnt("/", "/b") && (other = open("/b/log", O_WRONLY)) >= 0 && write(other, "three", 5) == 5, "append: a second mount");
	ok(ftruncate(fd, 6) && errno == EPERM, "append: cut off what another mount wrote");
	ok(!ftruncate(fd, 20), "append: a longer file");
	ok(!put("/a/other", "x") && rename("/a/other", "/a/log") && errno == EPERM, "append: another file in place of the log");
	ok(rename("/a/log", "/a/log2") && errno == EPERM && unlink("/a/log") && errno == EPERM, "append: rename and unlink");
	close(other);
	close(fd);
}

static void owner(void)
{
	struct stat st;
	int i, fd;

	ok(!stat("/a/host-file", &st) && st.st_uid == 1000 && st.st_gid == 1000, "hostfs_owner=1000");
	ok(!chown("/a/host-file", 7, 7) && !stat("/a/host-file", &st) && st.st_uid == 1000, "chown changes nothing");
	as_user(1000, 1);
	as_user(1001, 0);
	ok(!mkdir("/a/sub", 0755) && !mnt("/sub", "/x1") && !put("/x1/here", "here"), "owner: mount a directory");
	ready("move");
	for (i = 0; i < 400 && !access("/a/sub", F_OK); i++)
		usleep(50000);
	fd = open("/x1/after", O_CREAT | O_WRONLY, 0600);
	ok(i < 400 && fd < 0, "owner: write to a directory that the host moved out of DIR");
	ok(access("/x1/here", F_OK), "owner: read there");
}

static void super(int special)
{
	struct stat st;
	char p[64];
	int d;

	ok(!put("/a/prog", "x") && !chmod("/a/prog", 0755), "super: a program");
	ok((chmod("/a/prog", 04755) == 0) == special && !stat("/a/prog", &st) && !!(st.st_mode & S_ISUID) == special,
	   special ? "super: a setuid file with special" : "super: a setuid file");
	// The kernel makes a file of mknod() as open() does: with no such bits.
	ok(!mknod("/a/suid", S_IFREG | 06755, 0) && !stat("/a/suid", &st) && !(st.st_mode & (S_ISUID | S_ISGID)), "super: mknod of a setuid file");
	ok(!mkdir("/a/dir", 0755) && !chmod("/a/dir", 02775), "super: a directory that gives its group");
	if (!special)
		ok(mknod("/a/null", S_IFCHR | 0666, makedev(1, 3)) && errno == EPERM && access("/a/null", F_OK), "super: a device node on the host");
	ok(!mkfifo("/a/pipe", 0600), "super: a FIFO");
	// The host has made this one. Whoever writes to it runs as its owner.
	d = open("/a/host-suid", O_WRONLY);
	ok((d >= 0) == special, "super: write to a setuid file of the host");
	close(d);
	ok(has("/a/host-suid", "host") && (truncate("/a/host-suid", 4) == 0) == special, "super: read and truncate it");
	// A held directory that is a program by now.
	ok(!mnt("/", "/b") && !mkdir("/a/held", 0755) && (d = open("/a/held", O_PATH | O_DIRECTORY)) >= 0, "super: hold a directory");
	ok(!rmdir("/b/held") && !put("/b/held", "x") && !chmod("/b/held", 0755), "super: put a program in its place");
	snprintf(p, sizeof(p), "/proc/self/fd/%d", d);
	chmod(p, 04755);
	ok(!stat("/b/held", &st) && !!(st.st_mode & S_ISUID) == special, "super: chmod of a held directory that is a program by now");
	close(d);
}

static void closed(const char *out)
{
	ok(mnt("/", "/a") && errno == EPERM, "closed: a mount of /");
	ok(mnt(out, "/x1") && errno == EPERM, "closed: a mount of a directory");
	ok(mnt_new(out, "/x2"), "closed: a mount(8) of a directory");
}

static void all(const char *out)
{
	ok(!mnt(out, "/x1") && has("/x1/secret", "secret"), "all: a mount of a directory");
	ok(!mnt_new(out, "/x2") && has("/x2/secret", "secret"), "all: a mount(8) of a directory");
}

static void root(const char *out)
{
	struct statfs fs;

	ok(!statfs("/", &fs) && fs.f_type == 0x00c0ffee, "root: / is a hostfs");
	ok(has("/host-file", "host") && !put("/from-root", "guest") && has("/from-root", "guest"), "root: read and write in it");
	ok(!mnt("/", "/a") && has("/a/host-file", "host"), "root: a second mount of DIR");
	ok(mnt("/up.host", "/x1") && mnt(out, "/x2"), "root: a mount of a directory outside of DIR");
}

static void hung(int sig)
{
	(void)sig;
}

int main(void)
{
	const char *mode = getenv("mode") ?: "", *out = getenv("out") ?: "/", *w;

	mkdir("/proc", 0755);
	mount("proc", "/proc", "proc", 0, NULL);
	setvbuf(stdout, NULL, _IOLBF, 0);
	signal(SIGALRM, hung);
	if (!strcmp(mode, "closed")) {
		closed(out);
	} else if (!strcmp(mode, "all")) {
		all(out);
	} else if (!strcmp(mode, "root")) {
		root(out);
	} else if (!strcmp(mode, "shares")) {
		shares();
	} else if (!strcmp(mode, "keep")) {
		keep();
	} else if (!strcmp(mode, "absent")) {
		absent();
	} else if (!strcmp(mode, "wrong")) {
		wrong();
	} else if (mnt("/", "/a")) {
		ok(0, "the mount of DIR");
	} else if (!strcmp(mode, "owner")) {
		owner();
	} else if (!strcmp(mode, "append")) {
		append();
	} else if (!strcmp(mode, "super")) {
		super(!!getenv("special"));
	} else {
		memory();
		work();
		if (!(w = getenv("xattr")) || atoi(w))
			xattr();
		escape(out);
	}
	printf("hostfs: %d checks passed\n", passed);
	printf(bad ? "PODOS-BOOT-FAIL\n" : "PODOS-BOOT-OK\n");
	fflush(stdout);
	sync();
	reboot(RB_POWER_OFF);
	return 1;
}
