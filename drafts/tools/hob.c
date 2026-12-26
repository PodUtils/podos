// hob: init; 4000 files on a share: open, read, close; stat; create. us per file, best of 5 passes
#include <fcntl.h>
#include <stdio.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e6 + t.tv_nsec / 1e3; }
int main(void)
{
	char n[64], b[512]; struct stat st; double best[4] = { 1e9, 1e9, 1e9, 1e9 }, t; int N = 4000, held[64];
	mkdir("/h", 0755); mount("dev", "/dev", "devtmpfs", 0, NULL); mount("none", "/h", "hostfs", 0, "/");
	mkdir("/h/d", 0755); mkdir("/h/d/e", 0755);
	t = now();
	for (int i = 0; i < N; i++) { snprintf(n, sizeof n, "/h/d/e/f%d", i); int f = open(n, O_CREAT | O_WRONLY, 0644); if (write(f, n, 20) != 20) return 1; close(f); }
	best[3] = (now() - t) / N;
	for (int p = 0; p < 5; p++) {
		t = now(); for (int i = 0; i < N; i++) { snprintf(n, sizeof n, "/h/d/e/f%d", i); int f = open(n, O_RDONLY); if (read(f, b, sizeof b) != 20) return 2; close(f); }
		t = (now() - t) / N; if (p == 0) best[0] = t; else if (t < best[1]) best[1] = t;
		t = now(); for (int i = 0; i < N; i++) { snprintf(n, sizeof n, "/h/d/e/f%d", i); stat(n, &st); } t = (now() - t) / N; if (t < best[2]) best[2] = t;
	}
	(void)held;
	printf("HOB create %.1f first-read %.1f read-again %.1f stat %.2f us\n", best[3], best[0], best[1], best[2]); fflush(stdout); sync(); reboot(RB_POWER_OFF); return 0;
}
