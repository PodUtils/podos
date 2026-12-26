#define _GNU_SOURCE
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec*1e3+t.tv_nsec/1e6;}
static char b[1<<20];
int main(void){ mkdir("/dev",0755); mount("dev","/dev","devtmpfs",0,NULL); mkdir("/proc",0755); mount("proc","/proc","proc",0,NULL);
 size_t n=400UL<<20; char*p=mmap(NULL,n,3,MAP_PRIVATE|MAP_ANONYMOUS,-1,0); for(size_t i=0;i<n;i+=4096)p[i]=1;
 const char*f[]={"/proc/self/smaps","/proc/self/smaps_rollup","/proc/self/status"};
 for(int k=0;k<3;k++){double best=1e9;for(int r=0;r<5;r++){double t=now();int fd=open(f[k],O_RDONLY);while(read(fd,b,sizeof b)>0);close(fd);t=now()-t;if(t<best)best=t;} printf("COST %s %.2f ms with 400 MiB\n",f[k],best);} fflush(stdout); sync(); reboot(RB_POWER_OFF); }
